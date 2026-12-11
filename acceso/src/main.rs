#![forbid(unsafe_code)]

mod bloqueos;

use axum::{
    body::{to_bytes, Body},
    extract::{Request, State},
    http::{header, HeaderMap, HeaderValue, StatusCode},
    response::{IntoResponse, Response},
    routing::{get, post},
    Router,
};
use base64::{engine::general_purpose::URL_SAFE_NO_PAD, Engine};
use data_encoding::BASE32;
use hmac::{Hmac, Mac};
use hyper::server::conn::http1;
use hyper_util::{
    rt::{TokioIo, TokioTimer},
    service::TowerToHyperService,
};
use rand::{rngs::OsRng, RngCore};
use sha1::Sha1;
use std::{
    collections::HashMap,
    sync::{Arc, Mutex},
    time::{Duration, Instant, SystemTime, UNIX_EPOCH},
};
use subtle::ConstantTimeEq;

const PAGE: &str = include_str!("../login.html");
/// Duración por defecto de la sesión (horas). Se cambia con ACCESO_SESION_HORAS.
const DEFAULT_SESSION_HOURS: u64 = 8;
const MAX_SESSION_HOURS: u64 = 168;
/// Sesiones simultáneas guardadas en memoria; al superarlo se descarta la más antigua.
const MAX_SESSIONS: usize = 64;
/// Tiempo durante el que el código usado para escribir sigue valiendo en esa sesión.
const WRITE_WINDOW: Duration = Duration::from_secs(5 * 60);
/// Ventana y presupuesto de intentos fallidos (compartidos por login y apagado).
const WINDOW: Duration = Duration::from_secs(15 * 60);
const MAX_FAILURES: usize = 10;
const REQUEST_TIMEOUT: Duration = Duration::from_secs(4);

#[derive(Clone, Copy, Eq, Hash, PartialEq)]
enum Scheme {
    Lan,
    Vpn,
}

impl Scheme {
    fn from_headers(headers: &HeaderMap) -> Option<Self> {
        match value(headers, "x-homelab-scheme") {
            "https" => Some(Self::Lan),
            "http" => Some(Self::Vpn),
            _ => None,
        }
    }

    fn cookie(self) -> &'static str {
        match self {
            Self::Lan => "hl_lan_session",
            Self::Vpn => "hl_vpn_session",
        }
    }
}

struct Access {
    key: Vec<u8>,
    current_step: fn() -> u64,
    session: Duration,
    ledger: Mutex<Ledger>,
    blocklist: Arc<Mutex<bloqueos::Blocklist>>,
}

/// Responde 403 si CrowdSec ha bloqueado la IP del cliente (la pasa Nginx).
fn banned(access: &Access, headers: &HeaderMap) -> bool {
    let ip = value(headers, "x-real-ip");
    !ip.is_empty()
        && access
            .blocklist
            .lock()
            .unwrap()
            .blocked(ip, Instant::now())
            .is_some()
}

fn blocked_page() -> Response {
    reply(
        StatusCode::FORBIDDEN,
        PAGE.replacen(
            "<form",
            "<p role=\"alert\">Esta direcci&#243;n est&#225; bloqueada temporalmente por actividad sospechosa.</p><form hidden",
            1,
        ),
    )
}

fn security_status(access: &Access) -> Response {
    let now = Instant::now();
    let list = access.blocklist.lock().unwrap();
    let active = list.active(now);
    let body = serde_json::json!({
        "enabled": list.enabled,
        "synced": list.last_sync.map(|time| now.duration_since(time).as_secs()),
        "count": active.len(),
        "blocked": active.iter().take(50).map(|(value, decision)| serde_json::json!({
            "value": value,
            "reason": decision.reason,
            "remaining": decision.until.duration_since(now).as_secs(),
        })).collect::<Vec<_>>(),
    });
    (
        StatusCode::OK,
        [
            ("cache-control", "no-store"),
            ("content-type", "application/json"),
        ],
        body.to_string(),
    )
        .into_response()
}

#[derive(Default)]
struct Ledger {
    sessions: HashMap<(Scheme, String), Instant>,
    last_step: Option<u64>,
    /// Código con el que cada sesión activó la escritura y hasta cuándo vale.
    writers: HashMap<(Scheme, String), (String, Instant)>,
    failures: Vec<Instant>,
}

impl Ledger {
    fn limited(&mut self, now: Instant) -> bool {
        self.failures
            .retain(|time| now.duration_since(*time) < WINDOW);
        self.failures.len() >= MAX_FAILURES
    }

    /// Acepta el código del paso actual o del anterior (cambio de código mientras
    /// se escribe o reloj del móvil algo adelantado). Un código ya usado, o uno
    /// anterior a él, no vuelve a valer.
    fn accept_code(&mut self, key: &[u8], step: u64, supplied: &str, now: Instant) -> bool {
        let matched = [step, step.saturating_sub(1)]
            .into_iter()
            .find(|candidate| {
                !self.last_step.is_some_and(|last| *candidate <= last)
                    && bool::from(totp(key, *candidate).as_bytes().ct_eq(supplied.as_bytes()))
            });
        let Some(matched) = matched else {
            self.failures.push(now);
            return false;
        };
        self.last_step = Some(matched);
        true
    }

    /// Escribir exige un código TOTP aparte del login. El mismo código se acepta
    /// en esa sesión durante WRITE_WINDOW; ya caducado se rechaza sin contar fallo.
    fn authorize_write(
        &mut self,
        key: &[u8],
        step: u64,
        session: (Scheme, String),
        supplied: &str,
        now: Instant,
    ) -> bool {
        if supplied.is_empty() {
            return false;
        }
        if let Some((code, until)) = self.writers.get(&session) {
            if bool::from(code.as_bytes().ct_eq(supplied.as_bytes())) {
                return *until > now;
            }
        }
        if self.limited(now) || !self.accept_code(key, step, supplied, now) {
            return false;
        }
        let sessions = &self.sessions;
        self.writers.retain(|key, _| sessions.contains_key(key));
        self.writers
            .insert(session, (supplied.to_owned(), now + WRITE_WINDOW));
        true
    }

    fn insert_session(&mut self, key: (Scheme, String), expiry: Instant, now: Instant) {
        self.sessions.retain(|_, expiry| *expiry > now);
        while self.sessions.len() >= MAX_SESSIONS {
            let Some(oldest) = self
                .sessions
                .iter()
                .min_by_key(|(_, expiry)| **expiry)
                .map(|(key, _)| key.clone())
            else {
                break;
            };
            self.sessions.remove(&oldest);
        }
        self.sessions.insert(key, expiry);
    }
}

fn session_duration(raw: Option<&str>) -> Duration {
    let hours = raw
        .and_then(|value| value.trim().parse::<u64>().ok())
        .filter(|hours| (1..=MAX_SESSION_HOURS).contains(hours))
        .unwrap_or(DEFAULT_SESSION_HOURS);
    Duration::from_secs(hours * 3600)
}

fn totp(key: &[u8], step: u64) -> String {
    let mut mac =
        Hmac::<Sha1>::new_from_slice(key).expect("HMAC acepta claves de cualquier tamaño");
    mac.update(&step.to_be_bytes());
    let digest = mac.finalize().into_bytes();
    let offset = usize::from(digest[19] & 15);
    let value = u32::from_be_bytes(digest[offset..offset + 4].try_into().unwrap());
    format!("{:06}", (value & 0x7fff_ffff) % 1_000_000)
}

fn step() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_secs()
        / 30
}

fn value<'a>(headers: &'a HeaderMap, name: &str) -> &'a str {
    headers
        .get(name)
        .and_then(|v| v.to_str().ok())
        .unwrap_or_default()
}

fn reply(status: StatusCode, body: impl Into<Body>) -> Response {
    (
        status,
        [
            ("cache-control", "no-store"),
            ("content-type", "text/html; charset=utf-8"),
            ("content-security-policy", "default-src 'none'; style-src 'unsafe-inline'; script-src 'sha256-k1zWAwY6JRkrJ9m+VrmxPNIPiqJZK7bQSrdbMR8TvkU=' 'sha256-b5jhy/Z0bm4EWq4N0opbxlH8ML6uYrwedj7tmlM1ZnA='; form-action 'self'; frame-ancestors 'none'; base-uri 'none'"),
        ],
        body.into(),
    ).into_response()
}

fn session_token(headers: &HeaderMap, scheme: Scheme) -> Option<&str> {
    headers
        .get_all(header::COOKIE)
        .iter()
        .filter_map(|v| v.to_str().ok())
        .flat_map(|line| line.split(';'))
        .filter_map(|part| part.trim().split_once('='))
        .filter(|(name, _)| *name == scheme.cookie())
        .map(|(_, token)| token)
        .last()
}

/// Con `Referrer-Policy: no-referrer` (lo fija Nginx) los navegadores envían
/// `Origin: null` en los formularios; en ese caso vale `Sec-Fetch-Site`, que
/// una web ajena no puede falsificar.
fn same_origin(headers: &HeaderMap) -> bool {
    let protocol = value(headers, "x-homelab-scheme");
    let host = value(headers, "host");
    let origin = value(headers, "origin");
    !host.is_empty()
        && (origin == format!("{protocol}://{host}")
            || (origin == "null" && value(headers, "sec-fetch-site") == "same-origin"))
}

fn check_session(access: &Access, headers: &HeaderMap, poweroff: bool) -> Response {
    let Some(scheme) = Scheme::from_headers(headers) else {
        return reply(StatusCode::UNAUTHORIZED, "");
    };
    if banned(access, headers) {
        return reply(StatusCode::FORBIDDEN, "");
    }
    let token = session_token(headers, scheme);
    let mut ledger = access.ledger.lock().unwrap();
    let now = Instant::now();
    if !token.is_some_and(|token| {
        ledger
            .sessions
            .get(&(scheme, token.to_owned()))
            .is_some_and(|expiry| *expiry > now)
    }) {
        return reply(StatusCode::UNAUTHORIZED, "");
    }
    if poweroff
        && (ledger.limited(now)
            || !ledger.accept_code(
                &access.key,
                (access.current_step)(),
                value(headers, "x-homelab-poweroff-code"),
                now,
            ))
    {
        return reply(StatusCode::FORBIDDEN, "");
    }
    if !poweroff
        && value(headers, "x-homelab-write") == "1"
        && !token.is_some_and(|token| {
            ledger.authorize_write(
                &access.key,
                (access.current_step)(),
                (scheme, token.to_owned()),
                value(headers, "x-homelab-code"),
                now,
            )
        })
    {
        return reply(StatusCode::UNAUTHORIZED, "");
    }
    reply(StatusCode::NO_CONTENT, "")
}

async fn login(State(access): State<Arc<Access>>, request: Request) -> Response {
    let headers = request.headers();
    let Some(scheme) = Scheme::from_headers(headers) else {
        return reply(StatusCode::FORBIDDEN, "");
    };
    if banned(&access, headers) {
        return blocked_page();
    }
    if !same_origin(headers) {
        return reply(StatusCode::FORBIDDEN, "");
    }
    if !value(headers, "content-type")
        .split(';')
        .next()
        .unwrap_or_default()
        .trim()
        .eq_ignore_ascii_case("application/x-www-form-urlencoded")
    {
        return reply(StatusCode::UNSUPPORTED_MEDIA_TYPE, "");
    }
    let Ok(length) = value(headers, "content-length").parse::<usize>() else {
        return reply(StatusCode::PAYLOAD_TOO_LARGE, "");
    };
    if !(1..=64).contains(&length) {
        return reply(StatusCode::PAYLOAD_TOO_LARGE, "");
    }
    let body = match tokio::time::timeout(REQUEST_TIMEOUT, to_bytes(request.into_body(), 64)).await
    {
        Ok(Ok(body)) if body.len() == length && body.is_ascii() => body,
        _ => return reply(StatusCode::BAD_REQUEST, ""),
    };
    let fields = form_urlencoded::parse(&body);
    let supplied = fields
        .filter(|(_, value)| !value.is_empty())
        .find(|(name, _)| name == "code")
        .map(|(_, value)| value)
        .unwrap_or_default();
    let mut ledger = access.ledger.lock().unwrap();
    let now = Instant::now();
    if ledger.limited(now) {
        return reply(
            StatusCode::TOO_MANY_REQUESTS,
            PAGE.replacen(
                "<form",
                "<p role=\"alert\">Demasiados intentos fallidos. Espera unos minutos antes de volver a probar.</p><form",
                1,
            ),
        );
    }
    if !ledger.accept_code(&access.key, (access.current_step)(), &supplied, now) {
        return reply(
            StatusCode::FORBIDDEN,
            PAGE.replacen(
                "<form",
                "<p role=\"alert\">C&#243;digo incorrecto o ya usado. Introduce el c&#243;digo que muestra ahora la aplicaci&#243;n.</p><form",
                1,
            ),
        );
    }

    let mut random = [0; 32];
    OsRng.fill_bytes(&mut random);
    let token = URL_SAFE_NO_PAD.encode(random);
    let secure = if scheme == Scheme::Lan {
        "; Secure"
    } else {
        ""
    };
    let cookie = format!(
        "{}={token}; HttpOnly; SameSite=Strict; Path=/; Max-Age={}{secure}",
        scheme.cookie(),
        access.session.as_secs()
    );
    ledger.insert_session((scheme, token), now + access.session, now);
    let mut response = reply(StatusCode::SEE_OTHER, "");
    response
        .headers_mut()
        .insert(header::LOCATION, HeaderValue::from_static("/"));
    response
        .headers_mut()
        .insert(header::SET_COOKIE, HeaderValue::from_str(&cookie).unwrap());
    response
}

/// Cierra la sesión del navegador que la pide (todas las apps comparten la cookie).
fn logout(access: &Access, headers: &HeaderMap) -> Response {
    let Some(scheme) = Scheme::from_headers(headers) else {
        return reply(StatusCode::FORBIDDEN, "");
    };
    if !same_origin(headers) {
        return reply(StatusCode::FORBIDDEN, "");
    }
    if let Some(token) = session_token(headers, scheme) {
        access
            .ledger
            .lock()
            .unwrap()
            .sessions
            .remove(&(scheme, token.to_owned()));
    }
    let secure = if scheme == Scheme::Lan {
        "; Secure"
    } else {
        ""
    };
    let cookie = format!(
        "{}=; HttpOnly; SameSite=Strict; Path=/; Max-Age=0{secure}",
        scheme.cookie()
    );
    let mut response = reply(StatusCode::NO_CONTENT, "");
    response
        .headers_mut()
        .insert(header::SET_COOKIE, HeaderValue::from_str(&cookie).unwrap());
    response
}

fn router(access: Arc<Access>) -> Router {
    Router::new()
        .route(
            "/_login",
            get(
                |State(access): State<Arc<Access>>, headers: HeaderMap| async move {
                    if banned(&access, &headers) {
                        blocked_page()
                    } else {
                        reply(StatusCode::OK, PAGE)
                    }
                },
            )
            .merge(post(login)),
        )
        .route(
            "/_logout",
            post(
                |State(access): State<Arc<Access>>, headers: HeaderMap| async move {
                    logout(&access, &headers)
                },
            ),
        )
        .route(
            "/check",
            get(
                |State(access): State<Arc<Access>>, headers: HeaderMap| async move {
                    check_session(&access, &headers, false)
                },
            ),
        )
        .route(
            "/seguridad",
            get(|State(access): State<Arc<Access>>| async move { security_status(&access) }),
        )
        .route(
            "/check-poweroff",
            get(
                |State(access): State<Arc<Access>>, headers: HeaderMap| async move {
                    check_session(&access, &headers, true)
                },
            ),
        )
        .with_state(access)
}

#[tokio::main(flavor = "multi_thread", worker_threads = 2)]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let key = std::fs::read_to_string("/run/secrets/totp")?;
    let key = BASE32.decode(key.trim().to_ascii_uppercase().as_bytes())?;
    if key.len() < 20 {
        return Err("Clave TOTP demasiado corta".into());
    }
    let access = Arc::new(Access {
        key,
        current_step: step,
        session: session_duration(std::env::var("ACCESO_SESION_HORAS").ok().as_deref()),
        ledger: Mutex::default(),
        blocklist: Arc::default(),
    });
    // CrowdSec es opcional: sin clave, el acceso funciona igual sin bloqueos.
    if let Ok(key) = std::fs::read_to_string("/run/secrets/crowdsec") {
        let key = key.trim().to_owned();
        if !key.is_empty() {
            let address =
                std::env::var("CROWDSEC_LAPI").unwrap_or_else(|_| "10.213.118.2:8080".into());
            bloqueos::spawn(access.blocklist.clone(), address, key);
        }
    }
    let listener = tokio::net::TcpListener::bind("0.0.0.0:9090").await?;
    serve(listener, router(access)).await?;
    Ok(())
}

async fn serve(listener: tokio::net::TcpListener, app: Router) -> std::io::Result<()> {
    let slots = Arc::new(tokio::sync::Semaphore::new(32));
    loop {
        let permit = slots
            .clone()
            .acquire_owned()
            .await
            .expect("semaphore remains open");
        let (stream, _) = listener.accept().await?;
        let service = TowerToHyperService::new(app.clone());
        tokio::spawn(async move {
            let _permit = permit;
            let _ = http1::Builder::new()
                .timer(TokioTimer::new())
                .header_read_timeout(REQUEST_TIMEOUT)
                .keep_alive(false)
                .serve_connection(TokioIo::new(stream), service)
                .await;
        });
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use tower::ServiceExt;

    const KEY: &[u8] = b"12345678901234567890";

    fn fixture() -> Arc<Access> {
        Arc::new(Access {
            key: KEY.to_vec(),
            current_step: || 1,
            session: Duration::from_secs(3600),
            ledger: Mutex::default(),
            blocklist: Arc::default(),
        })
    }

    fn login_request(origin: &str, body: String) -> Request {
        Request::post("/_login")
            .header("host", "homelab")
            .header("origin", origin)
            .header("x-homelab-scheme", "https")
            .header("content-type", "application/x-www-form-urlencoded")
            .header("content-length", body.len())
            .body(Body::from(body))
            .unwrap()
    }

    fn check(path: &str, scheme: &str, cookie: &str, code: &str) -> Request {
        Request::get(path)
            .header("x-homelab-scheme", scheme)
            .header("cookie", cookie)
            .header("x-homelab-poweroff-code", code)
            .body(Body::empty())
            .unwrap()
    }

    #[test]
    fn known_code_and_shared_replay_protection() {
        assert_eq!(totp(KEY, 1), "287082");
        let mut ledger = Ledger::default();
        let now = Instant::now();
        assert!(ledger.accept_code(KEY, 1, "287082", now));
        assert!(!ledger.accept_code(KEY, 1, "287082", now));
        assert!(ledger.accept_code(KEY, 2, &totp(KEY, 2), now));
    }

    #[test]
    fn previous_code_is_accepted_once_and_never_after_a_newer_one() {
        let now = Instant::now();
        let mut ledger = Ledger::default();
        assert!(ledger.accept_code(KEY, 5, &totp(KEY, 4), now));
        assert!(!ledger.accept_code(KEY, 5, &totp(KEY, 4), now));
        assert!(ledger.accept_code(KEY, 5, &totp(KEY, 5), now));
        let mut ledger = Ledger::default();
        assert!(ledger.accept_code(KEY, 5, &totp(KEY, 5), now));
        assert!(!ledger.accept_code(KEY, 6, &totp(KEY, 5), now));
        assert!(!ledger.accept_code(KEY, 5, &totp(KEY, 3), now));
    }

    #[test]
    fn session_store_is_bounded_and_duration_is_validated() {
        let now = Instant::now();
        let mut ledger = Ledger::default();
        for index in 0..(MAX_SESSIONS + 5) {
            ledger.insert_session(
                (Scheme::Lan, index.to_string()),
                now + Duration::from_secs(60 + index as u64),
                now,
            );
        }
        assert_eq!(ledger.sessions.len(), MAX_SESSIONS);
        assert!(!ledger.sessions.contains_key(&(Scheme::Lan, "0".into())));
        assert!(ledger
            .sessions
            .contains_key(&(Scheme::Lan, (MAX_SESSIONS + 4).to_string())));
        assert_eq!(session_duration(None), Duration::from_secs(8 * 3600));
        assert_eq!(session_duration(Some("12")), Duration::from_secs(12 * 3600));
        for invalid in ["0", "169", "x", ""] {
            assert_eq!(
                session_duration(Some(invalid)),
                Duration::from_secs(8 * 3600)
            );
        }
    }

    #[tokio::test]
    async fn login_issues_secure_cookie_and_keeps_schemes_separate() {
        let app = router(fixture());
        let response = app
            .clone()
            .oneshot(login_request(
                "https://homelab",
                format!("code={}", totp(KEY, 1)),
            ))
            .await
            .unwrap();
        assert_eq!(response.status(), StatusCode::SEE_OTHER);
        assert_eq!(response.headers()[header::LOCATION], "/");
        let cookie = response.headers()[header::SET_COOKIE].to_str().unwrap();
        assert!(cookie.starts_with("hl_lan_session="));
        assert!(cookie.contains("HttpOnly; SameSite=Strict; Path=/; Max-Age=3600; Secure"));
        let session = cookie.split(';').next().unwrap();
        for (scheme, expected) in [
            ("https", StatusCode::NO_CONTENT),
            ("http", StatusCode::UNAUTHORIZED),
        ] {
            let response = app
                .clone()
                .oneshot(check("/check", scheme, session, ""))
                .await
                .unwrap();
            assert_eq!(response.status(), expected);
        }
    }

    #[test]
    fn writing_needs_its_own_code_which_expires() {
        let mut ledger = Ledger::default();
        let session = (Scheme::Lan, "abc".to_owned());
        ledger.sessions.insert(session.clone(), Instant::now() + WINDOW);
        let now = Instant::now();
        let code = totp(KEY, 1);
        assert!(!ledger.authorize_write(KEY, 1, session.clone(), "", now));
        assert!(ledger.authorize_write(KEY, 1, session.clone(), &code, now));
        assert!(ledger.authorize_write(KEY, 1, session.clone(), &code, now));
        assert!(!ledger.authorize_write(KEY, 1, (Scheme::Vpn, "abc".into()), &code, now));
        let failures = ledger.failures.len();
        assert!(!ledger.authorize_write(KEY, 1, session, &code, now + WRITE_WINDOW));
        assert_eq!(ledger.failures.len(), failures);
    }

    #[tokio::test]
    async fn browser_form_with_null_origin_logs_in_when_same_origin() {
        let mut request = login_request("null", format!("code={}", totp(KEY, 1)));
        request
            .headers_mut()
            .insert("sec-fetch-site", HeaderValue::from_static("same-origin"));
        let response = router(fixture()).oneshot(request).await.unwrap();
        assert_eq!(response.status(), StatusCode::SEE_OTHER);
    }

    #[tokio::test]
    async fn crowdsec_ban_blocks_login_and_session_checks() {
        let access = fixture();
        access.blocklist.lock().unwrap().apply(
            &serde_json::json!({"new": [{"value": "192.168.1.66", "scope": "Ip", "type": "ban", "duration": "1h"}]}),
            Instant::now(),
        );
        access.ledger.lock().unwrap().sessions.insert(
            (Scheme::Lan, "abc".into()),
            Instant::now() + Duration::from_secs(3600),
        );
        let app = router(access);
        let mut request = check("/check", "https", "hl_lan_session=abc", "");
        request
            .headers_mut()
            .insert("x-real-ip", HeaderValue::from_static("192.168.1.66"));
        assert_eq!(
            app.clone().oneshot(request).await.unwrap().status(),
            StatusCode::FORBIDDEN
        );
        let mut request = login_request("https://homelab", format!("code={}", totp(KEY, 1)));
        request
            .headers_mut()
            .insert("x-real-ip", HeaderValue::from_static("192.168.1.66"));
        assert_eq!(
            app.clone().oneshot(request).await.unwrap().status(),
            StatusCode::FORBIDDEN
        );
        let mut request = check("/check", "https", "hl_lan_session=abc", "");
        request
            .headers_mut()
            .insert("x-real-ip", HeaderValue::from_static("192.168.1.20"));
        assert_eq!(
            app.clone().oneshot(request).await.unwrap().status(),
            StatusCode::NO_CONTENT
        );
        let status = app
            .oneshot(Request::get("/seguridad").body(Body::empty()).unwrap())
            .await
            .unwrap();
        let body = to_bytes(status.into_body(), 4096).await.unwrap();
        let body: serde_json::Value = serde_json::from_slice(&body).unwrap();
        assert_eq!(body["count"], 1);
        assert_eq!(body["blocked"][0]["value"], "192.168.1.66");
    }

    #[tokio::test]
    async fn logout_revokes_the_session_only_from_the_same_origin() {
        let access = fixture();
        access.ledger.lock().unwrap().sessions.insert(
            (Scheme::Lan, "abc".into()),
            Instant::now() + Duration::from_secs(3600),
        );
        let app = router(access);
        let request = |origin: &str| {
            Request::post("/_logout")
                .header("host", "homelab")
                .header("origin", origin)
                .header("x-homelab-scheme", "https")
                .header("cookie", "hl_lan_session=abc")
                .body(Body::empty())
                .unwrap()
        };
        let session = || check("/check", "https", "hl_lan_session=abc", "");
        let response = app.clone().oneshot(request("https://otro")).await.unwrap();
        assert_eq!(response.status(), StatusCode::FORBIDDEN);
        assert_eq!(
            app.clone().oneshot(session()).await.unwrap().status(),
            StatusCode::NO_CONTENT
        );
        let response = app
            .clone()
            .oneshot(request("https://homelab"))
            .await
            .unwrap();
        assert_eq!(response.status(), StatusCode::NO_CONTENT);
        assert!(response.headers()[header::SET_COOKIE]
            .to_str()
            .unwrap()
            .starts_with("hl_lan_session=; HttpOnly; SameSite=Strict; Path=/; Max-Age=0"));
        assert_eq!(
            app.oneshot(session()).await.unwrap().status(),
            StatusCode::UNAUTHORIZED
        );
    }

    #[tokio::test]
    async fn poweroff_needs_a_session_and_rejects_reuse() {
        let access = fixture();
        access.ledger.lock().unwrap().sessions.insert(
            (Scheme::Vpn, "fixture".into()),
            Instant::now() + Duration::from_secs(3600),
        );
        let app = router(access);
        let code = totp(KEY, 1);
        for (cookie, status) in [
            ("", StatusCode::UNAUTHORIZED),
            ("hl_vpn_session=fixture", StatusCode::NO_CONTENT),
            ("hl_vpn_session=fixture", StatusCode::FORBIDDEN),
        ] {
            let response = app
                .clone()
                .oneshot(check("/check-poweroff", "http", cookie, &code))
                .await
                .unwrap();
            assert_eq!(response.status(), status);
        }
    }

    #[tokio::test]
    async fn login_checks_origin_body_limit_and_failure_budget() {
        let app = router(fixture());
        let mut opaque = login_request("null", "code=0".into());
        opaque
            .headers_mut()
            .insert("sec-fetch-site", HeaderValue::from_static("cross-site"));
        assert_eq!(
            app.clone().oneshot(opaque).await.unwrap().status(),
            StatusCode::FORBIDDEN
        );
        for (origin, body, status) in [
            ("https://otro", "code=0".into(), StatusCode::FORBIDDEN),
            ("null", "code=0".into(), StatusCode::FORBIDDEN),
            (
                "https://homelab",
                "x".repeat(65),
                StatusCode::PAYLOAD_TOO_LARGE,
            ),
        ] {
            assert_eq!(
                app.clone()
                    .oneshot(login_request(origin, body))
                    .await
                    .unwrap()
                    .status(),
                status
            );
        }
        for attempt in 0..=MAX_FAILURES {
            let response = app
                .clone()
                .oneshot(login_request("https://homelab", "code=0".into()))
                .await
                .unwrap();
            assert_eq!(
                response.status(),
                if attempt == MAX_FAILURES {
                    StatusCode::TOO_MANY_REQUESTS
                } else {
                    StatusCode::FORBIDDEN
                }
            );
        }
    }

    #[tokio::test]
    async fn partial_request_does_not_block_another_connection() {
        use tokio::io::{AsyncReadExt, AsyncWriteExt};
        use tokio::net::{TcpListener, TcpStream};

        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let address = listener.local_addr().unwrap();
        let server = tokio::spawn(serve(listener, router(fixture())));

        let mut partial = TcpStream::connect(address).await.unwrap();
        partial
            .write_all(b"GET /check HTTP/1.1\r\nHost: homelab\r\n")
            .await
            .unwrap();
        let mut ready = TcpStream::connect(address).await.unwrap();
        ready
            .write_all(b"GET /check HTTP/1.0\r\nHost: homelab\r\nX-Homelab-Scheme: https\r\n\r\n")
            .await
            .unwrap();
        let mut response = Vec::new();
        tokio::time::timeout(Duration::from_secs(2), ready.read_to_end(&mut response))
            .await
            .unwrap()
            .unwrap();
        assert!(response.starts_with(b"HTTP/1.0 401"));
        server.abort();
    }
}

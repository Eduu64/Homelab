//! Lista de IPs bloqueadas por CrowdSec.
//!
//! El servicio de acceso hace de "bouncer": cada pocos segundos pide a la API
//! local de CrowdSec las decisiones nuevas y retiradas, y Nginx consulta al
//! servicio de acceso en cada petición, así que una IP bloqueada deja de ver
//! el portal y todas las apps. Si CrowdSec no responde se conserva la última
//! lista (no se desbloquea a nadie por un fallo de red interna).

use serde_json::Value;
use std::{
    collections::HashMap,
    net::IpAddr,
    sync::{Arc, Mutex},
    time::{Duration, Instant},
};
use tokio::{
    io::{AsyncReadExt, AsyncWriteExt},
    net::TcpStream,
};

/// Tope de entradas guardadas: protege la memoria del contenedor (40 MB).
const MAX_DECISIONS: usize = 20_000;
const MAX_RESPONSE: usize = 2 * 1024 * 1024;
const POLL: Duration = Duration::from_secs(10);
const TIMEOUT: Duration = Duration::from_secs(5);

#[derive(Clone, Debug, PartialEq)]
pub struct Decision {
    pub reason: String,
    pub until: Instant,
}

#[derive(Default)]
pub struct Blocklist {
    /// Clave: IP o rango CIDR tal como lo envía CrowdSec.
    entries: HashMap<String, Decision>,
    /// Claves con "/" (rangos CIDR), para no recorrer todo el mapa en cada petición.
    ranges: Vec<String>,
    pub last_sync: Option<Instant>,
    pub enabled: bool,
}

fn parse_duration(text: &str) -> Duration {
    // Formato de Go: "3h59m58.1s", "45m", "-1s"...
    let mut total = 0f64;
    let mut number = String::new();
    for ch in text.trim_start_matches('-').chars() {
        if ch.is_ascii_digit() || ch == '.' {
            number.push(ch);
            continue;
        }
        let value: f64 = number.parse().unwrap_or(0.0);
        number.clear();
        total += value
            * match ch {
                'h' => 3600.0,
                'm' => 60.0,
                's' => 1.0,
                _ => 0.0,
            };
    }
    if text.starts_with('-') {
        return Duration::ZERO;
    }
    Duration::from_secs_f64(total.min(365.0 * 86400.0))
}

fn contains(range: &str, ip: IpAddr) -> bool {
    let Some((base, bits)) = range.split_once('/') else {
        return range.parse::<IpAddr>().is_ok_and(|other| other == ip);
    };
    let (Ok(base), Ok(bits)) = (base.parse::<IpAddr>(), bits.parse::<u32>()) else {
        return false;
    };
    match (base, ip) {
        (IpAddr::V4(base), IpAddr::V4(ip)) if bits <= 32 => {
            let mask = if bits == 0 {
                0
            } else {
                u32::MAX << (32 - bits)
            };
            u32::from(base) & mask == u32::from(ip) & mask
        }
        (IpAddr::V6(base), IpAddr::V6(ip)) if bits <= 128 => {
            let mask = if bits == 0 {
                0
            } else {
                u128::MAX << (128 - bits)
            };
            u128::from(base) & mask == u128::from(ip) & mask
        }
        _ => false,
    }
}

impl Blocklist {
    pub fn blocked(&self, ip: &str, now: Instant) -> Option<&Decision> {
        let ip: IpAddr = ip.trim().parse().ok()?;
        let ip = match ip {
            IpAddr::V6(v6) => v6.to_ipv4_mapped().map(IpAddr::V4).unwrap_or(ip),
            other => other,
        };
        let alive = |decision: &&Decision| decision.until > now;
        if let Some(decision) = self.entries.get(&ip.to_string()).filter(alive) {
            return Some(decision);
        }
        self.ranges
            .iter()
            .filter(|range| contains(range, ip))
            .filter_map(|range| self.entries.get(range))
            .find(alive)
    }

    pub fn active(&self, now: Instant) -> Vec<(String, Decision)> {
        let mut list: Vec<_> = self
            .entries
            .iter()
            .filter(|(_, decision)| decision.until > now)
            .map(|(value, decision)| (value.clone(), decision.clone()))
            .collect();
        // Primero lo detectado en este equipo; las listas importadas, al final.
        list.sort_by(|a, b| {
            let imported = |d: &Decision| d.reason.starts_with("lista-");
            imported(&a.1)
                .cmp(&imported(&b.1))
                .then(b.1.until.cmp(&a.1.until))
        });
        list
    }

    /// Aplica una respuesta de /v1/decisions/stream.
    pub fn apply(&mut self, body: &Value, now: Instant) {
        for item in body["deleted"].as_array().into_iter().flatten() {
            if let Some(value) = item["value"].as_str() {
                self.entries.remove(value);
            }
        }
        for item in body["new"].as_array().into_iter().flatten() {
            let scope = item["scope"].as_str().unwrap_or_default();
            let kind = item["type"].as_str().unwrap_or("ban");
            let Some(value) = item["value"].as_str() else {
                continue;
            };
            if !matches!(scope.to_ascii_lowercase().as_str(), "ip" | "range") || kind != "ban" {
                continue;
            }
            let reason = item["scenario"]
                .as_str()
                .unwrap_or("crowdsec")
                .chars()
                .take(120)
                .collect();
            let until = now + parse_duration(item["duration"].as_str().unwrap_or("4h"));
            self.entries
                .insert(value.to_owned(), Decision { reason, until });
        }
        self.entries.retain(|_, decision| decision.until > now);
        while self.entries.len() > MAX_DECISIONS {
            let Some(oldest) = self
                .entries
                .iter()
                .min_by_key(|(_, decision)| decision.until)
                .map(|(value, _)| value.clone())
            else {
                break;
            };
            self.entries.remove(&oldest);
        }
        self.ranges = self
            .entries
            .keys()
            .filter(|key| key.contains('/'))
            .cloned()
            .collect();
        self.last_sync = Some(now);
    }
}

async fn fetch(address: &str, key: &str, startup: bool) -> Result<Value, String> {
    let request = format!(
        "GET /v1/decisions/stream?startup={startup}&scopes=ip,range&origins=crowdsec,cscli,cscli-import HTTP/1.0\r\n\
         Host: crowdsec\r\nX-Api-Key: {key}\r\nUser-Agent: homelab-acceso/v1\r\n\r\n"
    );
    let work = async {
        let mut stream = TcpStream::connect(address)
            .await
            .map_err(|e| e.to_string())?;
        stream
            .write_all(request.as_bytes())
            .await
            .map_err(|e| e.to_string())?;
        let mut raw = Vec::new();
        stream
            .take(MAX_RESPONSE as u64 + 1)
            .read_to_end(&mut raw)
            .await
            .map_err(|e| e.to_string())?;
        if raw.len() > MAX_RESPONSE {
            return Err("respuesta demasiado grande".into());
        }
        let split = raw
            .windows(4)
            .position(|w| w == b"\r\n\r\n")
            .ok_or("respuesta sin cabeceras")?;
        let head = String::from_utf8_lossy(&raw[..split]);
        let status = head.split_whitespace().nth(1).unwrap_or_default();
        if status != "200" {
            return Err(format!("la API local respondió {status}"));
        }
        let body = &raw[split + 4..];
        if body.is_empty() || body == b"null" {
            return Ok(Value::Null);
        }
        serde_json::from_slice(body).map_err(|e| e.to_string())
    };
    tokio::time::timeout(TIMEOUT, work)
        .await
        .map_err(|_| "tiempo agotado".to_string())?
}

pub fn spawn(list: Arc<Mutex<Blocklist>>, address: String, key: String) {
    list.lock().unwrap().enabled = true;
    tokio::spawn(async move {
        let mut startup = true;
        let mut reported = false;
        loop {
            match fetch(&address, &key, startup).await {
                Ok(body) => {
                    if startup {
                        list.lock().unwrap().entries.clear();
                    }
                    list.lock().unwrap().apply(&body, Instant::now());
                    startup = false;
                    reported = false;
                }
                Err(error) => {
                    if !reported {
                        eprintln!("CrowdSec no disponible: {error}");
                        reported = true;
                    }
                    startup = true;
                }
            }
            tokio::time::sleep(POLL).await;
        }
    });
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn durations_and_ranges() {
        assert_eq!(
            parse_duration("3h59m58.5s"),
            Duration::from_secs_f64(14398.5)
        );
        assert_eq!(parse_duration("-5s"), Duration::ZERO);
        assert!(contains("10.0.0.0/8", "10.2.3.4".parse().unwrap()));
        assert!(!contains("10.0.0.0/8", "11.2.3.4".parse().unwrap()));
        assert!(contains("192.168.1.7", "192.168.1.7".parse().unwrap()));
        assert!(contains("2001:db8::/32", "2001:db8::1".parse().unwrap()));
    }

    #[test]
    fn stream_adds_removes_and_ignores_other_types() {
        let now = Instant::now();
        let mut list = Blocklist::default();
        list.apply(
            &json!({"new": [
                {"value": "192.168.1.50", "scope": "Ip", "type": "ban", "duration": "4h", "scenario": "crowdsecurity/http-probing"},
                {"value": "10.9.0.0/16", "scope": "Range", "type": "ban", "duration": "1h"},
                {"value": "192.168.1.51", "scope": "Ip", "type": "captcha", "duration": "4h"},
                {"value": "es", "scope": "Country", "type": "ban", "duration": "4h"}
            ], "deleted": null}),
            now,
        );
        assert!(list.blocked("192.168.1.50", now).is_some());
        assert!(list.blocked("::ffff:192.168.1.50", now).is_some());
        assert!(list.blocked("10.9.4.4", now).is_some());
        assert!(list.blocked("192.168.1.51", now).is_none());
        assert!(list.blocked("no-ip", now).is_none());
        assert_eq!(list.active(now).len(), 2);
        list.apply(
            &json!({"new": null, "deleted": [{"value": "192.168.1.50"}]}),
            now,
        );
        assert!(list.blocked("192.168.1.50", now).is_none());
        assert!(list
            .blocked("10.9.4.4", now + Duration::from_secs(7200))
            .is_none());
    }

    #[tokio::test]
    async fn fetch_reads_a_lapi_response() {
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let address = listener.local_addr().unwrap().to_string();
        tokio::spawn(async move {
            let (mut socket, _) = listener.accept().await.unwrap();
            let mut buffer = [0; 1024];
            let read = socket.read(&mut buffer).await.unwrap();
            let request = String::from_utf8_lossy(&buffer[..read]).to_string();
            assert!(request.contains("X-Api-Key: secreto"));
            assert!(request.contains("startup=true"));
            socket
                .write_all(b"HTTP/1.1 200 OK\r\nContent-Type: application/json\r\n\r\n{\"new\":[],\"deleted\":[]}")
                .await
                .unwrap();
        });
        let body = fetch(&address, "secreto", true).await.unwrap();
        assert!(body["new"].as_array().unwrap().is_empty());
    }
}

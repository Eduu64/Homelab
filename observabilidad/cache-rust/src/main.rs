use std::{
    collections::HashMap, env, fs,
    io::{BufRead, BufReader, Read, Write},
    os::unix::{fs::{FileTypeExt, PermissionsExt}, net::{UnixListener, UnixStream}},
    sync::{Arc, Mutex}, thread,
    time::{Duration, Instant},
};

const LIMIT: u64 = 4 * 1024 * 1024 + 4096;
const LIST: &str = "/containers/json?all=1";
type Cache = Arc<Mutex<HashMap<String, (Instant, Vec<u8>)>>>;

fn allowed(path: &str) -> bool {
    if path == LIST { return true; }
    let Some(rest) = path.strip_prefix("/containers/") else { return false };
    let Some((id, kind)) = rest.split_once('/') else { return false };
    id.len() == 64 && id.bytes().all(|c| c.is_ascii_digit() || (b'a'..=b'f').contains(&c))
        && matches!(kind, "json" | "stats?stream=false")
}

fn load(upstream: &str, path: &str) -> std::io::Result<Vec<u8>> {
    let mut socket = UnixStream::connect(upstream)?;
    socket.set_read_timeout(Some(Duration::from_secs(5)))?;
    socket.set_write_timeout(Some(Duration::from_secs(2)))?;
    write!(socket, "GET {path} HTTP/1.0\r\nHost: local\r\nConnection: close\r\n\r\n")?;
    let mut response = Vec::new();
    socket.take(LIMIT + 1).read_to_end(&mut response)?;
    if response.len() as u64 > LIMIT || response.windows(4).all(|p| p != b"\r\n\r\n") {
        return Err(std::io::ErrorKind::InvalidData.into());
    }
    Ok(response)
}

fn cached(upstream: &str, path: &str, cache: &Cache) -> std::io::Result<Vec<u8>> {
    if let Some((stored, response)) = cache.lock().unwrap().get(path) {
        if stored.elapsed() < Duration::from_secs(20) {
            return Ok(response.clone());
        }
    }
    let response = load(upstream, path)?;
    if response.starts_with(b"HTTP/1.0 200 ") && response.len() <= 128 * 1024 {
        let mut cache = cache.lock().unwrap();
        cache.retain(|_, (time, _)| time.elapsed() < Duration::from_secs(20));
        if cache.len() < 64 || cache.contains_key(path) {
            cache.insert(path.to_owned(), (Instant::now(), response.clone()));
        }
    }
    Ok(response)
}

fn handle(mut stream: UnixStream, upstream: &str, cache: &Cache) -> std::io::Result<()> {
    stream.set_read_timeout(Some(Duration::from_secs(2)))?;
    stream.set_write_timeout(Some(Duration::from_secs(2)))?;
    let mut line = Vec::new();
    BufReader::new((&stream).take(512)).read_until(b'\n', &mut line)?;
    let line = std::str::from_utf8(&line).unwrap_or_default();
    let mut parts = line.split_ascii_whitespace();
    let method = parts.next();
    let target = parts.next().unwrap_or_default();
    let version = parts.next();
    if method != Some("GET") || !matches!(version, Some("HTTP/1.0" | "HTTP/1.1"))
        || !line.ends_with("\r\n") || !allowed(target) {
        return stream.write_all(b"HTTP/1.0 404 Not Found\r\nContent-Length: 0\r\n\r\n");
    }
    match cached(upstream, target, cache) {
        Ok(response) => stream.write_all(&response),
        Err(_) => stream.write_all(b"HTTP/1.0 502 Bad Gateway\r\nContent-Length: 0\r\n\r\n"),
    }
}

fn main() -> std::io::Result<()> {
    let upstream = env::var("METRICS_UPSTREAM").expect("METRICS_UPSTREAM");
    let socket = env::var("METRICS_SOCKET").expect("METRICS_SOCKET");
    if let Ok(info) = fs::symlink_metadata(&socket) {
        if !info.file_type().is_socket() || UnixStream::connect(&socket).is_ok() {
            return Err(std::io::ErrorKind::AlreadyExists.into());
        }
        fs::remove_file(&socket)?;
    }
    let listener = UnixListener::bind(&socket)?;
    fs::set_permissions(&socket, fs::Permissions::from_mode(0o660))?;
    let cache: Cache = Arc::default();
    let poll_cache = cache.clone();
    let poll_upstream = upstream.clone();
    thread::spawn(move || loop {
        let _ = cached(&poll_upstream, LIST, &poll_cache);
        thread::sleep(Duration::from_secs(10));
    });
    for stream in listener.incoming() {
        let _ = handle(stream?, &upstream, &cache);
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn only_filters_existing_metric_endpoints() {
        assert!(allowed(LIST));
        let id = "a".repeat(64);
        assert!(allowed(&format!("/containers/{id}/stats?stream=false")));
        assert!(allowed(&format!("/containers/{id}/json")));
        assert!(!allowed(&format!("/containers/{id}/stats")));
        assert!(!allowed("/info"));
    }
    #[test]
    fn reuses_successful_metrics_and_does_not_cache_failures() {
        let socket_path = std::env::temp_dir().join(format!(
            "homelab-metrics-test-{}.sock", std::process::id()
        ));
        let listener = UnixListener::bind(&socket_path).unwrap();
        let server = thread::spawn(move || {
            for status in ["502 Bad Gateway", "200 OK"] {
                let (mut client, _) = listener.accept().unwrap();
                client.set_read_timeout(Some(Duration::from_secs(2))).unwrap();
                let mut reader = BufReader::new(&client);
                let mut line = String::new();
                reader.read_line(&mut line).unwrap();
                assert_eq!(line, "GET /containers/json?all=1 HTTP/1.0\r\n");
                loop {
                    line.clear();
                    if reader.read_line(&mut line).unwrap() == 0 || line == "\r\n" { break; }
                }
                write!(client, "HTTP/1.0 {status}\r\nContent-Length: 2\r\n\r\n[]").unwrap();
            }
        });
        let cache: Cache = Arc::default();
        let upstream = socket_path.to_str().unwrap();
        assert!(cached(upstream, LIST, &cache).unwrap().starts_with(b"HTTP/1.0 502"));
        let success = cached(upstream, LIST, &cache).unwrap();
        assert!(success.starts_with(b"HTTP/1.0 200"));
        server.join().unwrap();
        fs::remove_file(&socket_path).unwrap();
        assert_eq!(cached(upstream, LIST, &cache).unwrap(), success);
    }

}

use std::{
    io::{BufRead, BufReader, Write},
    net::{SocketAddr, TcpStream},
    os::unix::process::CommandExt,
    process::{Child, Command, ExitStatus, Stdio},
    sync::Mutex,
    thread,
    time::{Duration, Instant, SystemTime, UNIX_EPOCH},
};

const TERM_GRACE: Duration = Duration::from_secs(2);
const KILL_GRACE: Duration = Duration::from_secs(1);
const START_TIMEOUT: Duration = Duration::from_secs(5);

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum State { Starting, Running, Healthy, Degraded, Stopping, Failed, Stopped }
impl State {
    fn name(self) -> &'static str {
        match self {
            Self::Starting => "starting", Self::Running => "running",
            Self::Healthy => "healthy", Self::Degraded => "degraded",
            Self::Stopping => "stopping", Self::Failed => "failed",
            Self::Stopped => "stopped",
        }
    }
}
struct Job {
    id: String, owner: String, executable: String, port: u16, kind: i32,
    log: String, pid: u32, started: SystemTime, child: Child, state: State,
    exit_code: Option<i32>, last_error: Option<String>, http_health: bool,
}
static JOBS: Mutex<Vec<Job>> = Mutex::new(Vec::new());

fn escape_json(value: &str) -> String {
    let mut out = String::with_capacity(value.len() + 8);
    for c in value.chars() {
        match c {
            '"' => out.push_str("\\\""), '\\' => out.push_str("\\\\"),
            '\n' => out.push_str("\\n"), '\r' => out.push_str("\\r"),
            '\t' => out.push_str("\\t"), c if c.is_control() => out.push(' '),
            c => out.push(c),
        }
    }
    out
}
fn http_health(port: u16) -> bool {
    let addr = SocketAddr::from(([127, 0, 0, 1], port));
    let Ok(mut stream) = TcpStream::connect_timeout(&addr, Duration::from_millis(250)) else { return false; };
    let _ = stream.set_read_timeout(Some(Duration::from_millis(350)));
    let _ = stream.set_write_timeout(Some(Duration::from_millis(250)));
    if stream.write_all(b"GET / HTTP/1.0\r\nHost: 127.0.0.1\r\nConnection: close\r\n\r\n").is_err() { return false; }
    let mut line = String::new();
    if BufReader::new(stream).read_line(&mut line).is_err() { return false; }
    let mut parts = line.split_whitespace();
    let version_ok = matches!(parts.next(), Some("HTTP/1.0") | Some("HTTP/1.1"));
    let code_ok = parts.next().and_then(|s| s.parse::<u16>().ok()).map(|n| (200..500).contains(&n)).unwrap_or(false);
    version_ok && code_ok
}
fn reconcile(job: &mut Job) -> bool {
    match job.child.try_wait() {
        Ok(Some(status)) => {
            job.exit_code = status.code();
            job.state = if job.exit_code == Some(0) { State::Stopped } else { State::Failed };
            if job.exit_code != Some(0) {
                job.last_error = Some(format!("El proceso terminó inesperadamente (código {:?})", job.exit_code));
            }
            false
        }
        Ok(None) => {
            job.state = if job.http_health {
                if http_health(job.port) { State::Healthy } else { State::Degraded }
            } else { State::Running };
            true
        }
        Err(error) => {
            job.state = State::Failed;
            job.last_error = Some(format!("No se pudo consultar el proceso: {error}"));
            false
        }
    }
}
pub fn spawn(mut command: Command, id: String, owner: String, executable: String,
             port: u16, kind: i32, log: String, http: bool) -> Result<(), String> {
    {
        let mut jobs = JOBS.lock().map_err(|_| "El administrador de procesos no está disponible".to_string())?;
        for job in jobs.iter_mut() {
            if reconcile(job) && (job.port == port || job.id == id) {
                return Err("Ya existe un proceso Lynko activo con ese identificador o puerto".into());
            }
        }
        jobs.retain(|job| !matches!(job.state, State::Stopped | State::Failed));
    }
    command.stdin(Stdio::null());
    command.process_group(0);
    let child = command.spawn().map_err(|e| format!("No se pudo iniciar {executable}: {e}"))?;
    let pid = child.id();
    let started = SystemTime::now();
    JOBS.lock().map_err(|_| "No se pudo registrar el proceso".to_string())?.push(Job {
        id, owner, executable, port, kind, log, pid, started, child,
        state: State::Starting, exit_code: None, last_error: None, http_health: http,
    });
    if http {
        let deadline = Instant::now() + START_TIMEOUT;
        loop {
            let healthy = {
                let mut jobs = JOBS.lock().map_err(|_| "No se pudo comprobar el arranque".to_string())?;
                let Some(job) = jobs.iter_mut().find(|job| job.pid == pid) else {
                    return Err("El proceso desapareció durante el arranque".into());
                };
                if !reconcile(job) {
                    return Err(job.last_error.clone().unwrap_or_else(|| "El proceso terminó durante el arranque".into()));
                }
                job.state == State::Healthy
            };
            if healthy { return Ok(()); }
            if Instant::now() >= deadline {
                let _ = stop(port);
                return Err(format!("No hubo respuesta HTTP en 127.0.0.1:{port} dentro de {} segundos", START_TIMEOUT.as_secs()));
            }
            thread::sleep(Duration::from_millis(75));
        }
    }
    thread::sleep(Duration::from_millis(80));
    let mut jobs = JOBS.lock().map_err(|_| "No se pudo confirmar el arranque".to_string())?;
    if let Some(job) = jobs.iter_mut().find(|job| job.pid == pid) {
        if reconcile(job) && job.child.id() == pid { return Ok(()); }
        return Err(job.last_error.clone().unwrap_or_else(|| "El proceso terminó durante el arranque".into()));
    }
    Err("No se pudo confirmar la identidad del proceso iniciado".into())
}
pub fn state(port: u16) -> bool {
    let Ok(mut jobs) = JOBS.lock() else { return false; };
    if let Some(job) = jobs.iter_mut().find(|job| job.port == port) {
        return reconcile(job) && (!job.http_health || job.state == State::Healthy);
    }
    false
}
extern "C" { fn kill(pid: i32, signal: i32) -> i32; fn getpgid(pid: i32) -> i32; }
fn signal_owned_group(pid: u32, signal: i32) -> Result<(), String> {
    unsafe {
        if getpgid(pid as i32) != pid as i32 {
            return Err("No se pudo verificar el grupo de procesos propio de Lynko".into());
        }
        if kill(-(pid as i32), signal) != 0 {
            return Err(format!("No se pudo enviar la señal {signal} al grupo de Lynko"));
        }
    }
    Ok(())
}
pub fn stop(port: u16) -> Result<bool, String> {
    let mut jobs = JOBS.lock().map_err(|_| "El administrador de procesos no está disponible".to_string())?;
    let Some(index) = jobs.iter().position(|job| job.port == port) else { return Ok(false); };
    if !reconcile(&mut jobs[index]) { jobs.swap_remove(index); return Ok(false); }
    jobs[index].state = State::Stopping;
    let pid = jobs[index].pid;
    signal_owned_group(pid, 15)?;
    let deadline = Instant::now() + TERM_GRACE;
    loop {
        match jobs[index].child.try_wait() {
            Ok(Some(status)) => {
                jobs[index].exit_code = status.code();
                jobs[index].state = State::Stopped;
                jobs.swap_remove(index);
                return Ok(false);
            }
            Ok(None) if Instant::now() < deadline => thread::sleep(Duration::from_millis(40)),
            Ok(None) => break,
            Err(error) => return Err(format!("No se pudo confirmar la detención: {error}")),
        }
    }
    signal_owned_group(pid, 9)?;
    let deadline = Instant::now() + KILL_GRACE;
    loop {
        match jobs[index].child.try_wait() {
            Ok(Some(status)) => {
                jobs[index].exit_code = status.code();
                jobs[index].state = State::Stopped;
                jobs.swap_remove(index);
                return Ok(false);
            }
            Ok(None) if Instant::now() < deadline => thread::sleep(Duration::from_millis(25)),
            Ok(None) => {
                jobs[index].state = State::Failed;
                jobs[index].last_error = Some("El proceso sigue activo después de SIGKILL".into());
                return Err(jobs[index].last_error.clone().unwrap());
            }
            Err(error) => return Err(format!("No se pudo confirmar la terminación forzada: {error}")),
        }
    }
}
pub fn shutdown() -> Vec<String> {
    let ports: Vec<u16> = JOBS.lock().map(|jobs| jobs.iter().map(|j| j.port).collect()).unwrap_or_default();
    let mut errors = Vec::new();
    for port in ports { if let Err(e) = stop(port) { errors.push(format!("{port}: {e}")); } }
    errors
}
pub fn snapshot() -> String {
    let mut jobs = JOBS.lock().unwrap_or_else(|e| e.into_inner());
    let mut rows = Vec::new();
    for job in jobs.iter_mut() {
        reconcile(job);
        let uptime = job.started.elapsed().unwrap_or_default().as_secs();
        rows.push(format!(
            "{{\"id\":\"{}\",\"owner\":\"{}\",\"executable\":\"{}\",\"pid\":{},\"port\":{},\"kind\":{},\"state\":\"{}\",\"started_at\":{},\"uptime\":{},\"exit_code\":{},\"last_error\":{},\"log\":\"{}\",\"restart_policy\":\"disabled\",\"restart_attempts\":0}}",
            escape_json(&job.id), escape_json(&job.owner), escape_json(&job.executable),
            job.pid, job.port, job.kind, job.state.name(),
            job.started.duration_since(UNIX_EPOCH).unwrap_or_default().as_secs(), uptime,
            job.exit_code.map(|v| v.to_string()).unwrap_or_else(|| "null".into()),
            job.last_error.as_ref().map(|v| format!("\"{}\"", escape_json(v))).unwrap_or_else(|| "null".into()),
            escape_json(&job.log)
        ));
    }
    format!("[{}]", rows.join(","))
}
#[cfg(test)]
mod tests {
    use super::*;
    use std::process::Command;
    #[test]
    fn refuses_double_start_and_stops_owned_group() {
        let port = 43191;
        let mut c = Command::new("/bin/sh"); c.args(["-c", "exec sleep 20"]);
        spawn(c, "test-job".into(), "fixture".into(), "/bin/sh".into(), port, 1, "/tmp/lynko-process-test.log".into(), false).unwrap();
        let mut duplicate = Command::new("/bin/sh"); duplicate.args(["-c", "exec sleep 20"]);
        assert!(spawn(duplicate, "test-job".into(), "fixture".into(), "/bin/sh".into(), port, 1, "/tmp/lynko-process-test.log".into(), false).is_err());
        assert!(state(port)); assert!(!stop(port).unwrap());
    }
    #[test]
    fn reports_unexpected_exit() {
        let port = 43192;
        let mut c = Command::new("/bin/sh"); c.args(["-c", "exit 7"]);
        spawn(c, "short-job".into(), "fixture".into(), "/bin/sh".into(), port, 1, "/tmp/lynko-process-test.log".into(), false).unwrap();
        thread::sleep(Duration::from_millis(100));
        assert!(!state(port));
        assert!(snapshot().contains("\"state\":\"failed\""));
        let _ = stop(port);
    }
    #[test]
    fn snapshot_contains_identity_and_safe_restart_default() {
        let port = 43193;
        let mut c = Command::new("/bin/sh"); c.args(["-c", "exec sleep 20"]);
        spawn(c, "identity-job".into(), "fixture-owner".into(), "/bin/sh".into(), port, 1, "/tmp/process.log".into(), false).unwrap();
        let data = snapshot();
        assert!(data.contains("\"owner\":\"fixture-owner\""));
        assert!(data.contains("\"restart_policy\":\"disabled\""));
        let _ = stop(port);
    }
}

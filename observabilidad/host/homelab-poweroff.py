import subprocess
import sys
import syslog

if sys.stdin.buffer.readline(16) != b"poweroff\n":
    raise SystemExit(1)

result = subprocess.run(
    ["/usr/bin/systemctl", "--no-block", "poweroff"],
    stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, timeout=4,
)
syslog.syslog(syslog.LOG_NOTICE, f"Homelab poweroff result={result.returncode}")
if result.returncode == 0:
    sys.stdout.buffer.write(b"ok\n")
    sys.stdout.buffer.flush()

"""Exercise cancellation while Docker's daemon is still starting a container."""
import os
from pathlib import Path
import signal
import subprocess
import sys
import tempfile
import time
import unittest

source = Path(__file__).parents[1] / "strata-container.py"


class ContainerTests(unittest.TestCase):
    def test_cancel_during_docker_run_waits_for_creation_then_stops_container(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            docker = root / "docker"
            docker.write_text(f"#!{sys.executable}\n" + '''
import os
from pathlib import Path
import sys
import time
root = Path(os.environ["FAKE_DOCKER_ROOT"])
action = sys.argv[1]
with (root / "calls").open("a") as calls:
    calls.write(action + "\\n")
if action == "run":
    (root / "creating").touch()
    while not (root / "finish-start").exists():
        time.sleep(0.02)
    (root / "container").touch()
    print("test-container-id")
elif action == "stop":
    assert sys.argv[-1] == "test-container-id"
    (root / "container").unlink()
elif action == "inspect":
    sys.exit(0 if (root / "container").exists() else 1)
else:
    sys.exit(2)
''')
            docker.chmod(0o755)
            env = dict(os.environ, PATH=str(root) + os.pathsep + os.environ["PATH"],
                       FAKE_DOCKER_ROOT=str(root))
            process = subprocess.Popen([sys.executable, str(source), "--rm", "test-image"],
                                       env=env, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
            try:
                deadline = time.monotonic() + 5
                while not (root / "creating").exists():
                    self.assertLess(time.monotonic(), deadline)
                    time.sleep(0.02)
                process.send_signal(signal.SIGTERM)
                time.sleep(0.1)
                self.assertIsNone(process.poll(), "Supervisor must wait for Docker startup")
                (root / "finish-start").touch()
                stdout, stderr = process.communicate(timeout=5)
                self.assertEqual(process.returncode, 0, stderr.decode())
                self.assertEqual((root / "calls").read_text().splitlines(), ["run", "stop", "inspect"])
                self.assertFalse((root / "container").exists())
            finally:
                (root / "finish-start").touch()
                if process.poll() is None:
                    process.kill()
                process.wait()


if __name__ == "__main__":
    unittest.main()

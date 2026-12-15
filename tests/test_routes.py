"""Use the production API locations with loopback upstreams and no public listeners."""
import os
import socket
import subprocess
import tempfile
import threading
import time
import unittest
from contextlib import ExitStack
from http.client import HTTPConnection
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path


root = Path(__file__).resolve().parents[1]


class Backend(BaseHTTPRequestHandler):
    def do_GET(self):
        self.send_response(200)
        self.end_headers()
        self.wfile.write(self.server.label.encode())


class RouteTests(unittest.TestCase):
    def test_api_ownership(self):
        with ExitStack() as stack:
            directory = Path(stack.enter_context(tempfile.TemporaryDirectory()))
            routes = (root / "nginx/templates/default.conf.template").read_text()
            routes = routes[routes.index("  location ~ ^/api/v1/(?:auth|me"):routes.index("  location /api/v1/ {")]
            routes = routes.replace("/etc/nginx/snippets/proxy-common.conf",str(root/"nginx/snippets/proxy-common.conf"))
            for name in ("identity", "community", "content", "prayer"):
                server = stack.enter_context(ThreadingHTTPServer(("127.0.0.1",0),Backend))
                server.label = name
                threading.Thread(target=server.serve_forever,daemon=True).start()
                stack.callback(server.shutdown)
                routes = routes.replace("$"+name+"_backend", "127.0.0.1:"+str(server.server_port))
            with socket.socket() as sock:
                sock.bind(("127.0.0.1",0))
                port = sock.getsockname()[1]
            conf = directory/"nginx.conf"
            conf.write_text(f"""daemon off; pid nginx.pid; error_log stderr; events {{}}
                http {{ client_body_temp_path body; proxy_temp_path proxy; fastcgi_temp_path fastcgi; uwsgi_temp_path uwsgi; scgi_temp_path scgi; access_log off; map $http_upgrade $connection_upgrade {{default upgrade;}}
                server {{ listen 127.0.0.1:{port}; {routes} location / {{ return 404; }} }} }}""")
            process = subprocess.Popen(["nginx","-p",str(directory),"-c",str(conf),"-e","stderr"])
            stack.callback(process.wait)
            stack.callback(process.terminate)
            for _ in range(50):
                if process.poll() is not None:
                    self.fail("nginx exited")
                try:
                    socket.create_connection(("127.0.0.1",port),.2).close()
                    break
                except OSError:
                    time.sleep(.05)
            for path, target in [
                ("/api/v1/occupations","content"),("/api/v1/admin/occupations/21","content"),
                ("/api/v1/admin/prayer-import-runs?limit=1","content"),
                ("/api/v1/admin/prayer-import-runs/1","content"),("/api/v1/dioceses","identity"),
                ("/api/v1/sessions","prayer"),("/v1/conversations","community"),
                ("/api/v1/admin/occupations-other",None),("/api/v1/admin/internal",None),
            ]:
                con = HTTPConnection("127.0.0.1",port,timeout=2)
                con.request("GET",path)
                response = con.getresponse()
                self.assertEqual(response.status,200 if target else 404)
                if target:
                    self.assertEqual(response.read().decode(),target)
                con.close()

    def test_rebind_waits_for_host_and_verifies_new_mounts(self):
        with ExitStack() as stack:
            directory = Path(stack.enter_context(tempfile.TemporaryDirectory()))
            script = root/"scripts/rebind-legacy-fpm-sockets.sh"
            fake = directory/"docker"
            fake.write_text("""#!/bin/sh
set -eu
if [ "$1" = compose ]; then
  echo recreate >> actions
  if [ -z "$STALE" ]; then
    for name in net test site; do stat -Lc '%d:%i' "$name.sock" > "$name.sock.mount"; done
  fi
elif [ "$3" = nginx ]; then echo test >> actions
else cat "$(basename "$6").mount"
fi
""")
            fake.chmod(0o700)
            paths = [directory/(name+".sock") for name in ("net.molitvavoina.ru","test.molitvavoina.ru","xn--80aaeb1adqhpdf8b.xn--p1ai")]
            def replace(n):
                paths[n].unlink(missing_ok=True)
                server = stack.enter_context(socket.socket(socket.AF_UNIX))
                server.bind(str(paths[n]))
            for i, name in enumerate(("net","test","site")):
                replace(i)
                (directory/(name+".sock")).symlink_to(paths[i])
            env = dict(os.environ,PATH=str(directory)+":"+os.environ["PATH"], MOLITVA_NGINX_REPO=str(root),
                       MOLITVA_FPM_SOCKET_DIR=str(directory),MOLITVA_FPM_REBIND_LOCK=str(directory/"deploy.lock"),
                       MOLITVA_FPM_WAIT_SECONDS="3", STALE="")
            def run():
                return subprocess.run(["sh",script],env=env,cwd=directory,timeout=8).returncode
            self.assertEqual(run(),0)
            self.assertEqual(run(),0)
            replace(0)
            self.assertEqual(run(),0)
            replace(0)
            replace(1)
            paths[2].unlink()
            timer=threading.Timer(.25,replace,args=[2])
            timer.start()
            self.assertEqual(run(),0)
            timer.join()
            self.assertEqual((directory/"actions").read_text().splitlines(),["recreate","test"]*3)
            replace(0)
            env.update(STALE="yes",MOLITVA_FPM_WAIT_SECONDS="0")
            self.assertNotEqual(run(),0)

import json
import os
import subprocess
import sys
import time
import unittest
import uuid

from PySide6 import QtCore, QtWidgets

from wisland.ipc import CommandServer, command_server_name, send_command


ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


class IpcTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.app = QtWidgets.QApplication.instance() or QtWidgets.QApplication([])

    def setUp(self):
        self.name = "wisland-test-%s-%s" % (os.getpid(), uuid.uuid4().hex)
        self.received = []
        self.server = CommandServer(self.name, self.handle, self.app)
        self.assertTrue(self.server.start())

    def tearDown(self):
        self.server.close()
        self.app.processEvents()

    def handle(self, command):
        self.received.append(command)
        if command == "status":
            return "visible;compact"
        if command in ("wake", "toggle", "quit", "ping"):
            return "ok"
        return "unknown-command"

    def request(self, command):
        code = (
            "import json,sys;"
            "from wisland.ipc import send_command;"
            "print(json.dumps(send_command(sys.argv[1],sys.argv[2],1500,debug=True)))"
        )
        process = subprocess.Popen(
            [sys.executable, "-B", "-c", code, command, self.name],
            cwd=ROOT,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
        )
        for _ in range(200):
            if process.poll() is not None:
                break
            self.app.processEvents(QtCore.QEventLoop.ProcessEventsFlag.AllEvents, 10)
            time.sleep(0.005)
        if process.poll() is None:
            process.kill()
        stdout, stderr = process.communicate(timeout=2)
        self.assertEqual(process.returncode, 0, "stdout=" + stdout + " stderr=" + stderr)
        return json.loads(stdout)

    def test_command_round_trip(self):
        for command in ("wake", "toggle", "quit", "ping"):
            with self.subTest(command=command):
                self.assertEqual(self.request(command), "ok")
        self.assertEqual(self.received, ["wake", "toggle", "quit", "ping"])

    def test_status_and_unknown_command(self):
        self.assertEqual(self.request("status"), "visible;compact")
        self.assertEqual(self.request("not-a-command"), "unknown-command")

    def test_missing_server_returns_none(self):
        self.server.close()
        self.assertIsNone(send_command("status", self.name, timeout=80))

    def test_invalid_command_is_rejected(self):
        for command in ("", "two\nlines", "two\rlines"):
            with self.subTest(command=command):
                with self.assertRaises(ValueError):
                    send_command(command, self.name)

    def test_server_name_is_stable_and_installation_specific(self):
        self.assertEqual(command_server_name(), command_server_name())
        self.assertTrue(command_server_name().startswith("wisland-"))
        self.assertNotEqual(command_server_name(), self.name)


if __name__ == "__main__":
    unittest.main()
import io
import unittest

from audit_trace import HEADER, audit


class AuditTests(unittest.TestCase):
    header = ",".join(HEADER)
    idle = "device,100,1,,0,0,idle,,,false,false,idle,,,false,false,ready"
    wait = "device,100,2,10,2,20,waiting,1,2,false,false,waiting,1,2,false,false,detected"
    duplicate = "device,100,3,,0,500,waiting,1,2,false,false,waiting,1,2,false,false,duplicate"

    def check(self, *rows, expected=(2,)):
        return audit(io.StringIO("\r\n".join([self.header, *rows])), "device", list(expected))

    def test_match_and_batch(self):
        result = self.check(self.idle, self.wait, self.duplicate)
        self.assertTrue(result["match"])
        self.assertEqual(result["max_last_notify_to_read_us"], 10)
        self.assertEqual(result["notifications"], 2)
        self.assertFalse(self.check(self.idle, self.wait, expected=(1, 2))["match"])

    def test_invalid_trace(self):
        for row in [self.wait.replace("device", "demo"), self.wait.replace(",2,10,", ",3,10,"),
                    self.wait.replace(",10,2,", ",40,2,"), self.wait.replace("1,2,", "1,1,"),
                    self.wait.replace("detected", "unsupported"), self.wait + ",unexpected"]:
            with self.assertRaises(ValueError):
                self.check(self.idle, row)
        with self.assertRaises(ValueError):
            self.check(self.wait)
        with self.assertRaises(ValueError):
            self.check(self.idle, self.wait, self.duplicate.replace("duplicate", "detected"))

    def test_udp_snapshot(self):
        idle = self.idle.replace("device,100,1,,0", "udp,100,1,0,1")
        wait = self.wait.replace("device", "udp").replace("10,2,20", "20,1,20")
        data = "\n".join([self.header, idle, wait])
        self.assertTrue(audit(io.StringIO(data), "udp", [2])["match"])
        with self.assertRaises(ValueError):
            audit(io.StringIO(data.replace("20,1,20", "10,1,20")), "udp", [2])

    def test_start_in_wait(self):
        waiting = self.wait.replace(",2,10,", ",1,10,").replace("detected", "needsIdle")
        self.assertTrue(self.check(waiting, expected=())["match"])


if __name__ == "__main__":
    unittest.main()

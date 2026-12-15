import datetime as dt
import json
import os
import sys
import tempfile
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(__file__), ".."))
import analyze  # noqa: E402

NOW = dt.datetime(2026, 12, 15, 12, 0)
LOG = """\
Dec 15 11:00:01 dnsmasq[812]: query[A] www.example.com from 192.168.50.67
Dec 15 11:00:01 dnsmasq[812]: forwarded www.example.com to 1.1.1.1
Dec 15 11:00:01 dnsmasq[812]: reply www.example.com is 93.184.216.34
Dec 15 11:00:02 dnsmasq[812]: query[AAAA] ads.doubleclick.net from 192.168.50.67
Dec 15 11:00:03 dnsmasq[812]: query[A] x7kq9zp2mvb8w4rt6yhn3jd5.evil.io from 192.168.50.88
Dec 15 11:00:04 dnsmasq[812]: query[HTTPS] Example.COM. from 192.168.50.99
"""
LEASES = "1765900000 aa:bb:cc:dd:ee:01 192.168.50.67 phone 01:aa\n1765900000 aa:bb:cc:dd:ee:02 192.168.50.88 * *\n"


class ParseTests(unittest.TestCase):
    def test_parses_only_queries_and_normalizes(self):
        q = list(analyze.parse_queries(LOG.splitlines()))
        self.assertEqual(len(q), 4)
        self.assertEqual(q[0], ("192.168.50.67", "www.example.com", "A"))
        self.assertEqual(q[3], ("192.168.50.99", "example.com", "HTTPS"))

    def test_blocklist_matches_subdomains_not_suffix_strings(self):
        bl = {"doubleclick.net"}
        self.assertTrue(analyze.on_blocklist("ads.doubleclick.net", bl))
        self.assertTrue(analyze.on_blocklist("doubleclick.net", bl))
        self.assertFalse(analyze.on_blocklist("notdoubleclick.net", bl))

    def test_random_names(self):
        self.assertTrue(analyze.looks_random("x7kq9zp2mvb8w4rt6yhn3jd5.evil.io"))
        self.assertFalse(analyze.looks_random("www.example.com"))
        self.assertFalse(analyze.looks_random("connectivitycheck.gstatic.com"))


class AnalyzeTests(unittest.TestCase):
    def setUp(self):
        self.leases = {"192.168.50.67": ("aa:bb:cc:dd:ee:01", "phone"),
                       "192.168.50.88": ("aa:bb:cc:dd:ee:02", "")}

    def test_findings_first_run(self):
        state = {}
        findings, per_dev = analyze.analyze(LOG.splitlines(), self.leases, {"doubleclick.net"}, state, NOW)
        text = "\n".join(findings)
        self.assertEqual(text.count("NEW DEVICE"), 3)
        self.assertIn("BLOCKLIST    phone [aa:bb:cc:dd:ee:01 192.168.50.67] looked up ads.doubleclick.net", text)
        self.assertIn("RANDOM-NAME", text)
        self.assertIn("ip:192.168.50.99", per_dev)
        # second run with no new lines: nobody is new any more
        findings2, _ = analyze.analyze([], self.leases, set(), state, NOW)
        self.assertEqual(findings2, [])

    def test_spike_detection(self):
        state = {"devices": {"aa:bb:cc:dd:ee:01": {"hostname": "phone", "ip": "192.168.50.67"}},
                 "history": {"aa:bb:cc:dd:ee:01": [50, 60, 40]}}
        lines = ["dnsmasq[1]: query[A] a.example.com from 192.168.50.67"] * 400
        findings, _ = analyze.analyze(lines, self.leases, set(), state, NOW)
        self.assertTrue(any(f.startswith("SPIKE") for f in findings), findings)
        self.assertEqual(state["history"]["aa:bb:cc:dd:ee:01"][-1], 400)


class EndToEndTests(unittest.TestCase):
    def test_main_reads_incrementally_and_handles_rotation(self):
        with tempfile.TemporaryDirectory() as d:
            log, leases = os.path.join(d, "dnsmasq.log"), os.path.join(d, "leases")
            state, reports = os.path.join(d, "state.json"), os.path.join(d, "reports")
            open(log, "w").write(LOG)
            open(leases, "w").write(LEASES)
            args = ["--log", log, "--leases", leases, "--blocklist", os.path.join(d, "none"),
                    "--state", state, "--reports", reports, "--quiet"]
            self.assertEqual(analyze.main(args), 0)
            st = json.load(open(state))
            self.assertEqual(st["devices"]["aa:bb:cc:dd:ee:01"]["hostname"], "phone")
            first_offset = st["log_pos"]["offset"]
            self.assertEqual(first_offset, len(LOG))

            with open(log, "a") as f:
                f.write("dnsmasq[1]: query[A] new.example.org from 192.168.50.67\n")
            analyze.main(args)
            self.assertGreater(json.load(open(state))["log_pos"]["offset"], first_offset)

            os.remove(log)  # simulate logrotate: new, smaller file
            open(log, "w").write("dnsmasq[1]: query[A] after.rotate.com from 192.168.50.67\n")
            analyze.main(args)
            latest = sorted(os.listdir(reports))[-1]
            self.assertIn("after.rotate.com", open(os.path.join(reports, latest)).read())


if __name__ == "__main__":
    unittest.main()

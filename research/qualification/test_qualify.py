import unittest

from qualify import validate


class QualificationTest(unittest.TestCase):
    def setUp(self):
        self.ticket = ("resp_one", "attempt", "model")
        self.item = dict(type="message", role="assistant", status="completed",
                         content=[dict(type="output_text", text="provisional [S1]")])
        self.body = dict(id="resp_one", object="response", status="completed", model="model",
                         metadata={"attempt": "attempt"}, output=[self.item])

    def test_agent(self):
        self.assertEqual(validate("agent", self.body, self.ticket), "provisional [S1]")

    def test_unrelated_or_incomplete(self):
        for change in (dict(id="resp_two"), dict(metadata={"attempt": "other"}), dict(status="in_progress"),
                       dict(output=[self.item, self.item]), dict(output=[dict(self.item, status="incomplete")])):
            with self.subTest(change=change), self.assertRaises(ValueError):
                validate("agent", dict(self.body, **change), self.ticket)

    def test_tool_requires_call(self):
        with self.assertRaises(ValueError):
            validate("lookup", self.body, self.ticket)

    def test_filing_rejects_changed_delta(self):
        self.item["content"][0]["text"] = '{"revision":1,"delta":30,"citations":["A","B"]}'
        with self.assertRaises(ValueError):
            validate("filing", self.body, self.ticket)

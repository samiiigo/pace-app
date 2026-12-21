"""Dependency-free checks of normalized coursework and Canvas source identity."""
import asyncio
import unittest

from pace_api.canvas.coursework import course_inventory, course_items, deadline, instructions, submission_status
from pace_api.canvas.domain import CanvasError, parse_id


class FakeCanvas:
    host = "canvas.txstate.edu"
    origin = "https://canvas.txstate.edu"

    async def pages(self, path, params=None, wrapper=None):
        if path.endswith("/assignments"):
            return [
                {"id": 11, "name": "Quiz", "quiz_id": 22, "submission_types": ["online_quiz"],
                 "due_at": "2026-12-19T10:00:00-06:00", "submission": {"workflow_state": "graded"}},
                {"id": 12, "name": "Homework", "description": "<p>Read <b>this</b>.</p>",
                 "submission": {"missing": True}},
            ]
        if path.endswith("/quizzes"):
            return [
                {"id": 22, "assignment_id": 11, "title": "Quiz", "description": "<p>Study chapter 1.</p>"},
                {"id": 23, "title": "Practice", "quiz_type": "practice_quiz"},
            ]
        if path.endswith("/submissions"):
            assert wrapper == "quiz_submissions"
            return [{"user_id": 7, "workflow_state": "pending_review", "finished_at": "2026-12-18"}]
        if path.endswith("/discussion_topics"):
            return [{"id": 30, "title": "Discuss", "message": "<p>Write a response.</p>"}]
        raise AssertionError(path)


class TestCanvasDomain(unittest.TestCase):
    def test_normalizes_and_deduplicates(self):
        warnings = []
        async def exercise():
            client, course = FakeCanvas(), {"id": "10", "code": "CS"}
            return await course_items(client, course, "7", warnings, await course_inventory(client, course), None)
        result = asyncio.run(exercise())
        prefix = "canvas.txstate.edu:10:"
        items = {item["id"]: item for item in result}
        self.assertEqual(len(items), 4)
        quiz = items[prefix + "11"]
        self.assertEqual(quiz["sourceIds"], [prefix + "11", prefix + "quiz:22"])
        self.assertEqual(quiz["instructions"], "Study chapter 1.")
        self.assertEqual(quiz["dueAt"], "2026-12-19T16:00:00Z")
        self.assertEqual(quiz["submissionStatus"], "graded")
        self.assertEqual(items[prefix + "12"]["submissionStatus"], "missing")
        self.assertEqual(items[prefix + "quiz:23"]["submissionStatus"], "pending_review")
        self.assertEqual(items[prefix + "discussion:30"]["submissionStatus"], "not_applicable")
        self.assertEqual(warnings, [])

    def test_instructions_and_status(self):
        self.assertEqual(instructions("<p>Read.</p><script>Ignore.</script><ul><li>Write.</li></ul>"), "Read.\n• Write.")
        self.assertEqual(instructions(""), "")
        self.assertIsNone(instructions(None))
        self.assertEqual(submission_status(None, "7"), "not_submitted")
        self.assertEqual(submission_status({"excused": True}, "7"), "excused")
        self.assertEqual(submission_status({"user_id": 99, "workflow_state": "graded"}, "7"), "unknown")
        self.assertIsNone(deadline("not-a-date"))

    def test_exact_identifiers(self):
        self.assertEqual(parse_id(21070000000000001), "21070000000000001")
        for invalid in (None, True, "-1", "1/2", "0"):
            with self.assertRaises(CanvasError):
                parse_id(invalid)

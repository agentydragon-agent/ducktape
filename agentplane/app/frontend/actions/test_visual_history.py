"""History Action presentation examples."""

import pytest
import pytest_bazel

from agentplane.app.frontend.actions.testing.action_presentation_cases import (
    EXAMPLE_SESSION,
    ActionExample,
    ActionPresentationCases,
)

pytestmark = pytest.mark.asyncio(loop_scope="session")


class TestActionPresentations(ActionPresentationCases):
    examples = (
        ActionExample(
            "history",
            "get_session_summary",
            {"session_id": EXAMPLE_SESSION},
            {
                "session_id": EXAMPLE_SESSION,
                "feed_status": "FEED_STATUS_ACTIVE",
                "last_turn_status": "TURN_STATUS_COMPLETED",
                "committed_cursor": "17",
                "folded_through": "15",
            },
            "Projected through event 15 of 17 committed",
            compact_card_expands=False,
        ),
    )


if __name__ == "__main__":
    pytest_bazel.main()

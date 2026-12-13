"""Observe native Window console previews and retained arguments separately."""

# gazelle:include_dep //testing/frontend_visual:fixtures

from typing import Any

import pytest
import pytest_bazel
from playwright.async_api import ConsoleMessage, Playwright

from testing.frontend_visual.context import deterministic_browser_context

pytest_plugins = ("testing.frontend_visual.fixtures",)
pytestmark = pytest.mark.asyncio(loop_scope="session")


@pytest.mark.parametrize(("literal", "key"), [("{n: 1}", "n"), ("[1]", "0")])
async def test_retained_arguments(playwright_driver: Playwright, literal: str, key: str) -> None:
    async with deterministic_browser_context(
        playwright_driver, viewport={"width": 800, "height": 600}, frozen_now_ms=None
    ) as context:
        page = await context.new_page()
        messages: list[ConsoleMessage] = []

        def record(message: ConsoleMessage) -> None:
            messages.append(message)

        page.on("console", record)
        cdp = await context.new_cdp_session(page)
        events: list[dict[str, Any]] = []

        def capture(event: dict[str, Any]) -> None:
            events.append(event)

        cdp.on("Runtime.consoleAPICalled", capture)
        await cdp.send("Runtime.enable")
        await page.evaluate(
            f"""() => {{
                const x = {literal}, y = {literal};
                console.log(x, x, y);
                console.log(x, y, y);
                x["{key}"] = 2;
                console.log(x, y, y);
                x["{key}"] = 3;
            }}"""
        )
        # Equal previews and first-handoff order [x, y] lose the middle argument.
        # Conversely, equal handles and final heap lose the value at call time.
        previews = [
            [next(p["value"] for p in arg["preview"]["properties"] if p["name"] == key) for arg in event["args"]]
            for event in events
        ]
        assert previews == [["1", "1", "1"], ["1", "1", "1"], ["2", "1", "1"]]
        assert await page.evaluate(
            """rows => {
                const [x, , y] = rows[0];
                return rows.map(row => row.map(v => v === x ? "x" : v === y ? "y" : "?"));
            }""",
            [message.args for message in messages],
        ) == [["x", "x", "y"], ["x", "y", "y"], ["x", "y", "y"]]
        assert await page.evaluate(
            "([rows, key]) => rows.map(row => row.map(v => v[key]))", [[m.args for m in messages], key]
        ) == [[3, 3, 1], [3, 1, 1], [3, 1, 1]]


if __name__ == "__main__":
    pytest_bazel.main()

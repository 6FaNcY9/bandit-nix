# SPDX-License-Identifier: AGPL-3.0-or-later
"""You.com web search over its free MCP endpoint: no key, no account, 100 queries a day.
https://you.com/docs/build-with-agents/mcp-server
"""

import json
import time

from dateutil import parser

from searx.exceptions import SearxEngineAPIException, SearxEngineTooManyRequestsException
from searx.network import post
from searx.result_types import EngineResults
from searx.utils import html_to_text

about = {
    "website": "https://you.com",
    "wikidata_id": None,
    "official_api_documentation": "https://you.com/docs/build-with-agents/mcp-server",
    "use_official_api": True,
    "require_api_key": False,
    "results": "JSON",
}

categories = ["general", "web"]
base_url = "https://api.you.com/mcp/free"
results_per_page = 20
MAX_WORDS, MAX_CHARS = 50, 400  # limits of the endpoint


def request(query, params):
    call = {
        "name": "you-search",
        "arguments": {"query": " ".join(query.split()[:MAX_WORDS])[:MAX_CHARS], "count": results_per_page},
    }
    params["url"] = base_url
    params["method"] = "POST"
    params["headers"]["Accept"] = "application/json, text/event-stream"
    params["headers"]["User-Agent"] = "SearXNG"  # a program that says so is let in, one that poses as a browser gets a 403
    params["json"] = {"jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": call}


def _date(value):
    try:
        return parser.parse(value) if value else None
    except (parser.ParserError, TypeError, OverflowError):
        return None


def _read(resp):
    """-> (text, error or None)"""
    answer = resp.json()
    result = answer.get("result") or {}
    text = " ".join(c.get("text") or "" for c in result.get("content") or [])
    failed = "error" in answer or result.get("isError") or text.startswith("Error:")
    return text, f"{answer.get('error') or ''} {text}".lower() if failed else None


def response(resp):
    text, why = _read(resp)
    if why and "rate limited" in why:  # about one answer in ten, whatever our pace; the next request gets through
        time.sleep(1)
        params = resp.search_params
        text, why = _read(post(params["url"], json=params["json"], headers=params["headers"], timeout=4))
    if why:
        # the message goes to the log: only its kind, it could repeat the query
        if "rate limited" not in why and ("limit" in why or "quota" in why):
            raise SearxEngineTooManyRequestsException(message="daily limit")
        raise SearxEngineAPIException("the endpoint reported an error")
    res = EngineResults()
    for hit in json.loads(text)["results"].get("web") or []:
        if not hit.get("url"):
            continue
        res.add(
            res.types.MainResult(
                url=hit["url"],
                title=html_to_text(hit.get("title") or hit["url"]),
                content=html_to_text(" ".join((hit.get("snippets") or [])[:2]) or hit.get("description") or "")[:500],
                publishedDate=_date(hit.get("page_age")),
            )
        )
    return res

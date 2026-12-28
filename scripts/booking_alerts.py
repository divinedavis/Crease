#!/usr/bin/env python3
"""Email each new pickup request from creasenyc.com, once.

The site's booking form promises "we'll text you shortly", so somebody has to
hear about it. Run every minute by crease-bookings.timer. A request is stamped
alerted_at only after the mail server has accepted the email, so a failure is
tried again on the next run.

Environment (crease-bookings.service): SUPABASE_URL and
SUPABASE_SERVICE_ROLE_KEY from the dispatcher's .env; SMTP_HOST, SMTP_PORT,
SMTP_USER, SMTP_PASSWORD and ALERT_TO from /etc/uptime-watch.env.
"""
from __future__ import annotations

import datetime
import json
import os
import smtplib
import ssl
import sys
import urllib.parse
import urllib.request
from email.message import EmailMessage

PORTAL = "https://portal.creasenyc.com"
MAX_PER_RUN = 10  # a flood of junk must not become a flood of email
TIERS = {
    "round_trip": "Round trip ($29.95)",
    "pickup_only": "Pickup only ($16.95)",
    "return_only": "Return only ($16.95)",
}


def one_line(value, limit: int = 200) -> str:
    """Visitor text: no line breaks, so it cannot add headers or fake lines."""
    return " ".join(str(value or "").split())[:limit]


def compose(row: dict) -> tuple[str, str]:
    name = one_line(row.get("name"), 80)
    lines = [
        "Somebody booked a pickup on creasenyc.com. They were told to expect a text.",
        "",
        f"Name:    {name}",
        f"Phone:   {one_line(row.get('phone'))}",
        f"Address: {one_line(row.get('address'), 300)}",
    ]
    for label, key in (("Access: ", "address_notes"), ("Email:  ", "email"),
                       ("When:   ", "preferred_when"), ("Bag:    ", "items_note")):
        if row.get(key):
            lines.append(f"{label} {one_line(row[key], 500)}")
    lines.append(f"Service: {TIERS.get(row.get('service_tier'), one_line(row.get('service_tier')))}")
    if row.get("lat") is None:
        lines.append("Note:    we could not find this address on the map. Check it before you confirm.")
    lines += ["", f"Mark it contacted or booked: {PORTAL}", "",
              "Nothing has been charged and no courier is booked."]
    test = "[your own test] " if row.get("owner") else ""
    return f"{test}New pickup request: {name}", "\n".join(lines)


def api(method: str, query: str, body: dict | None = None):
    key = os.environ["SUPABASE_SERVICE_ROLE_KEY"]
    req = urllib.request.Request(
        f"{os.environ['SUPABASE_URL']}/rest/v1/pickup_requests?{query}", method=method,
        data=json.dumps(body).encode() if body is not None else None,
        headers={"apikey": key, "Authorization": f"Bearer {key}", "Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=20) as res:
        raw = res.read()
    return json.loads(raw) if raw else None


def sender(user: str) -> str:
    """Its own address on the shared alerts mailbox (name+crease@domain).

    The owner's Gmail sends the plain alerts address straight to Trash, so a
    booking from it would never be seen (found with a test booking 2026-12-28).
    """
    local, _, domain = user.partition("@")
    return f"Crease bookings <{local}+crease@{domain}>"


def send(subject: str, body: str) -> None:
    msg = EmailMessage()
    msg["Subject"], msg["From"], msg["To"] = subject, sender(os.environ["SMTP_USER"]), os.environ["ALERT_TO"]
    msg.set_content(body)
    host, port = os.environ["SMTP_HOST"], int(os.environ.get("SMTP_PORT") or 465)
    ctx = ssl.create_default_context()
    if port == 465:
        with smtplib.SMTP_SSL(host, port, context=ctx, timeout=30) as s:
            s.login(os.environ["SMTP_USER"], os.environ["SMTP_PASSWORD"])
            s.send_message(msg)
    else:
        with smtplib.SMTP(host, port, timeout=30) as s:
            s.starttls(context=ctx)
            s.login(os.environ["SMTP_USER"], os.environ["SMTP_PASSWORD"])
            s.send_message(msg)


def run(api=api, send=send) -> int:
    rows = api("GET", "alerted_at=is.null&status=neq.spam&order=created_at.asc&limit=" + str(MAX_PER_RUN)) or []
    failed = 0
    for row in rows:
        try:
            send(*compose(row))
            now = datetime.datetime.now(datetime.timezone.utc).isoformat()
            api("PATCH", "id=eq." + urllib.parse.quote(str(row["id"])), {"alerted_at": now})
            print(f"{now} alerted {row['id']}")
        except Exception as err:  # keep going: one bad row must not hide the rest
            failed += 1
            print(f"could not alert {row['id']}: {type(err).__name__}: {err}", file=sys.stderr)
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(run())

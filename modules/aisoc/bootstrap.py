"""Script to make the local admin and the Dex login of AiSOC.
"""

import json
import os
import subprocess
import sys
import urllib.request

API = "http://api:8000/api/v1"


def call(method, path, body=None, token=None):
    req = urllib.request.Request(
        API + path,
        method=method,
        data=None if body is None else json.dumps(body).encode(),
    )
    req.add_header("Content-Type", "application/json")
    if token:
        req.add_header("Authorization", "Bearer " + token)
    with urllib.request.urlopen(req, timeout=30) as resp:
        return json.load(resp)


def main():
    email = os.environ["AISOC_ADMIN_EMAIL"]
    subprocess.run(
        [sys.executable, "-m", "app.scripts.bootstrap_admin", "--email", email],
        check=True,
    )
    login = {"email": email, "password": os.environ["AISOC_ADMIN_PASSWORD"]}
    token = call("POST", "/auth/login", login)["access_token"]

    want = {
        "provider": "oidc",
        "issuer": os.environ["OIDC_ISSUER"],
        "display_name": "Dex",
        "enabled": True,
        "allowed_email_domains": os.environ["AISOC_SSO_DOMAIN"],
        "default_role": "infosec",
    }
    found = [
        c["id"]
        for c in call("GET", "/sso-connections", token=token)
        if c["issuer"] == want["issuer"]
    ]
    if found:
        call("PATCH", "/sso-connections/" + found[0], want, token)
    else:
        call("POST", "/sso-connections", want, token)


if __name__ == "__main__":
    main()

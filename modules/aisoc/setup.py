"""Makes the AiSOC env files and redis.conf from the agenix secrets.
"""

import json
import os
import string
import sys


def read_env(path):
    """Reads NAME=value lines, as a shell would source them."""
    env = {}
    with open(path) as f:
        for line in f:
            line = line.strip()
            if not line or line.startswith("#"):
                continue
            name, _, value = line.removeprefix("export ").partition("=")
            env[name.strip()] = value.strip().strip("'\"")
    return env


def main():
    with open(sys.argv[1]) as f:
        cfg = json.load(f)

    secrets = read_env(cfg["envFile"])
    with open(cfg["dexSecret"]) as f:
        secrets["OIDC_CLIENT_SECRET"] = f.read().strip()
    missing = [n for n in cfg["required"] if not secrets.get(n)]
    if missing:
        sys.exit("aisoc-setup: not set: " + " ".join(missing))

    os.umask(0o022)
    os.makedirs(cfg["stack"], exist_ok=True)
    os.chdir(cfg["stack"])
    for name, values in cfg["templates"].items():
        with open(name + ".env", "w") as f:
            for key, value in values.items():
                value = string.Template(value).substitute(secrets)
                f.write(f"{key}={value}\n")
    with open("redis.conf", "w") as f:
        f.write(f"appendonly yes\nrequirepass {secrets['REDIS_PASSWORD']}\n")


if __name__ == "__main__":
    main()

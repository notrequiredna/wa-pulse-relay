#!/usr/bin/env python3
import os, json, urllib.request, urllib.error

API = "https://api.github.com"

def main():
    pat = os.getenv("WA_GH_PAT") or os.getenv("GITHUB_TOKEN")
    repo = os.getenv("GITHUB_REPOSITORY", "notrequiredna/wa-pulse-relay")
    wf = "pulse-relay.yml"
    ref = os.getenv("GITHUB_REF_NAME", "main")
    if not pat or not repo:
        print("[skip] missing WA_GH_PAT or repo")
        return

    headers = {
        "Accept": "application/vnd.github+json",
        "Authorization": f"Bearer {pat}",
        "X-GitHub-Api-Version": "2022-11-28",
        "User-Agent": "WA-Pulse-Supervisor/1.0",
    }
    try:
        req = urllib.request.Request(
            f"{API}/repos/{repo}/actions/workflows/{wf}/runs?status=in_progress&per_page=5",
            headers=headers,
        )
        with urllib.request.urlopen(req, timeout=15) as r:
            runs = json.loads(r.read().decode("utf-8")).get("workflow_runs", [])
            curr = str(os.getenv("GITHUB_RUN_ID", ""))
            others = [x for x in runs if str(x.get("id")) != curr]
            if others:
                print(f"[guard] active run {others[0]['id']} exists; skipping duplicate")
                return
    except Exception as e:
        print(f"[warn] active-run check failed: {e}")

    try:
        data = json.dumps({"ref": ref}).encode("utf-8")
        ph = dict(headers)
        ph["Content-Type"] = "application/json"
        req = urllib.request.Request(
            f"{API}/repos/{repo}/actions/workflows/{wf}/dispatches",
            data=data,
            headers=ph,
            method="POST",
        )
        with urllib.request.urlopen(req, timeout=15) as r:
            print("[ok] dispatched next 5h cycle" if r.status == 204 else f"[warn] HTTP {r.status}")
    except urllib.error.HTTPError as e:
        print(f"[err] dispatch HTTP {e.code}")
    except Exception as e:
        print(f"[err] dispatch error: {e}")

if __name__ == "__main__":
    main()

"""The service user must be able to write every folder Next saves pages into.

deploy.sh hands the code tree to root and gives the `crease` user only what it
has to write. Next 15.5.2x began saving re-rendered pages under
.next/server/route-cache, which was not on that list: until 2026-12-16 every
refresh of a neighborhood page, /guides or the sitemap logged "Failed to update
prerender cache ... EACCES" (100 to 450 lines a day in web.log) and the fresh
page was kept in memory only.

The folder must also stay out of the rsync excludes. An excluded path survives
`--delete`, and a page saved by the old build points at script files the new
build no longer has.
"""
import os
import re
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
WRITABLE = [
    "apps/portal/.next/cache",
    "apps/web/.next/cache",
    "apps/portal/.next/server/route-cache",
    "apps/web/.next/server/route-cache",
]


def deploy_script():
    with open(os.path.join(ROOT, "deploy", "deploy.sh")) as f:
        return f.read()


def command(script, start):
    """One remote command with its continuation lines joined."""
    lines = script.splitlines()
    i = next(n for n, line in enumerate(lines) if line.strip().startswith(start))
    out = lines[i]
    while out.rstrip().endswith("\\"):
        i += 1
        out = out.rstrip().rstrip("\\") + " " + lines[i]
    return out


class DeployCacheDirTests(unittest.TestCase):
    def test_every_folder_next_writes_is_made_and_given_to_the_service_user(self):
        script = deploy_script()
        made = command(script, "mkdir -p $REMOTE/apps/portal/.next/cache")
        owned = command(script, "chown -R $SERVICE_USER:$SERVICE_USER $REMOTE/apps/portal/.next/cache")
        for path in WRITABLE:
            with self.subTest(path=path):
                self.assertIn(f"$REMOTE/{path}", made)
                self.assertIn(f"$REMOTE/{path}", owned)

    def test_the_folders_are_handed_over_after_the_tree_goes_to_root(self):
        script = deploy_script()
        to_root = script.index("chown -R root:$SERVICE_USER $REMOTE")
        to_user = script.index("chown -R $SERVICE_USER:$SERVICE_USER $REMOTE/apps/portal/.next/cache")
        self.assertLess(to_root, to_user)

    def test_a_deploy_clears_pages_the_old_build_saved(self):
        script = deploy_script()
        excludes = re.findall(r"--exclude '([^']+)'", script)
        self.assertGreater(len(excludes), 3)
        for pattern in excludes:
            with self.subTest(exclude=pattern):
                self.assertNotIn("route-cache", pattern)
                self.assertNotIn(".next", pattern)


if __name__ == "__main__":
    unittest.main()

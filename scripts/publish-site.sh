#!/bin/zsh
# Publishes the website (landing page, privacy policy and screenshots from
# docs/) to the public repository that GitHub Pages serves and whose Issues
# take support requests. Only those files are published, never the app's
# source.
#
#   scripts/publish-site.sh ["commit message"]
set -euo pipefail
root=${0:A:h:h}
repo=${SITE_REPO:-nathanabrewer/hamsterometer}
site=$root/build/site
message=${1:-Update the website}
files=(index.html privacy.md icon.png popover.png dashboard.png widgets.png)

if [[ ! -d $site/.git ]]; then
  rm -rf $site
  gh repo clone $repo $site
fi
git -C $site pull --ff-only --quiet 2>/dev/null || true
for f in $files; do cp $root/docs/$f $site/$f; done
cat > $site/README.md <<'EOF'
# Hamsterometer

The website of Hamsterometer, a free menu bar monitor for macOS that shows how
much of your Mac you are using: <https://nathanabrewer.github.io/hamsterometer/>.

**Support:** report a problem or ask a question in
[Issues](https://github.com/nathanabrewer/hamsterometer/issues).

**Privacy:** the app collects nothing; see the
[privacy policy](https://nathanabrewer.github.io/hamsterometer/privacy).

This repository holds only the website. Copyright 2026 The Hamsterometer
authors. All rights reserved.
EOF
git -C $site add -A
if git -C $site diff --cached --quiet; then
  print "The website is already up to date"
  exit 0
fi
git -C $site commit --quiet -m "$message"
git -C $site push --quiet origin HEAD
print "Published $(git -C $site rev-parse --short HEAD) to $repo"

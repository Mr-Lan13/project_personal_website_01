#!/usr/bin/env bash
set -euo pipefail

site=/home/ubuntu/project_personal_website_01
exec 9>"$site/.deploy.lock"
flock -n 9 || exit 0

# The server fetches only built static files. It never executes repository code.
git -C "$site" fetch --quiet origin +refs/heads/site-build:refs/remotes/origin/site-build
source_commit=$(git -C "$site" show origin/site-build:deploy-version.json | sed -n 's/.*"commit":"\([0-9a-f]*\)".*/\1/p')
[[ "$source_commit" =~ ^[0-9a-f]{40}$ ]] || { echo 'Invalid release marker' >&2; exit 1; }

if [[ -f "$site/dist/deploy-version.json" ]] && grep -q "$source_commit" "$site/dist/deploy-version.json"; then
  exit 0
fi

release="$site/releases/$source_commit"
mkdir -p "$release"
git -C "$site" archive origin/site-build | tar -C "$release" -xf -
for page in index.html creative-lab.html creative-work.html resume.html; do
  test -s "$release/$page"
done
if find "$release" -type l -print -quit | grep -q .; then
  echo 'Release contains symbolic links' >&2
  exit 1
fi

if [[ -d "$site/dist" && ! -L "$site/dist" ]]; then
  test ! -e "$site/dist-before-auto-deploy"
  mv "$site/dist" "$site/dist-before-auto-deploy"
fi
ln -sfn "$release" "$site/dist-next"
mv -Tf "$site/dist-next" "$site/dist"
echo "Deployed $source_commit"

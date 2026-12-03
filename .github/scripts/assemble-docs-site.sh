#!/usr/bin/env bash
set -euo pipefail

build_dir=$1
site_dir=$2
: "${RUNNER_TEMP:?RUNNER_TEMP must be set}"
: "${GITHUB_REPOSITORY:?GITHUB_REPOSITORY must be set}"
project_name=${DOCS_PROJECT_NAME:-${GITHUB_REPOSITORY##*/}}
releases_after=${DOCS_RELEASES_AFTER:-}
historical_links=${DOCS_HISTORICAL_LINKS:-}
version_pattern='^v?[0-9]+\.[0-9]+\.[0-9]+$'
tag_pattern='^v?[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?(\+[0-9A-Za-z.-]+)?$'

if [ -n "$releases_after" ] && [[ ! "$releases_after" =~ $version_pattern ]]; then
  echo "Invalid DOCS_RELEASES_AFTER version: $releases_after" >&2
  exit 1
fi
scratch_dir=$(mktemp -d "${RUNNER_TEMP}/docs-site.XXXXXXXX")
cache_dir="${scratch_dir}/pages-cache"
tag_dir="${scratch_dir}/release-source"
release_list="${scratch_dir}/published-releases"
version_links="${scratch_dir}/version-links.html"

cleanup() {
  if [ -f "$tag_dir/.git" ]; then
    git worktree remove --force "$tag_dir"
  fi
  if [ -f "$cache_dir/.git" ]; then
    git worktree remove --force "$cache_dir"
  fi
  rm -rf -- "$scratch_dir"
}
trap cleanup EXIT

escape_html() {
  sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g' \
      -e 's/"/\&quot;/g' -e "s/'/\\&#39;/g"
}

gh api --paginate "repos/${GITHUB_REPOSITORY}/releases?per_page=100" \
  --jq '.[] | select(.draft == false) | .tag_name' > "$release_list"

if git ls-remote --exit-code --heads origin gh-pages > /dev/null; then
  git fetch origin refs/heads/gh-pages:refs/remotes/origin/gh-pages
  git worktree add --detach "$cache_dir" refs/remotes/origin/gh-pages
else
  status=$?
  if [ "$status" -ne 2 ]; then
    echo "Failed to check for the gh-pages branch." >&2
    exit "$status"
  fi
  git worktree add --orphan -b gh-pages "$cache_dir"
fi

mkdir -p "$site_dir"
rsync -a --exclude=.git --exclude=/.docs-cache/ "$cache_dir/" "$site_dir/"
mkdir -p "$site_dir/latest"
rsync -a --delete "$build_dir/html/" "$site_dir/latest/"
escaped_project_name=$(printf '%s' "$project_name" | escape_html)
cat > "$site_dir/index.html" <<EOF
<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <meta http-equiv="refresh" content="0; url=latest/">
  <title>${escaped_project_name} documentation</title>
</head>
<body>
  <p>Continue to the <a href="latest/">latest documentation</a>.</p>
</body>
</html>
EOF

cat > "$version_links" <<'EOF'
<section aria-label="Documentation versions">
  <h2>Documentation versions</h2>
  <ul>
EOF

while IFS= read -r tag; do
  [ -n "$tag" ] || continue
  if [[ ! "$tag" =~ $tag_pattern ]]; then
    echo "Skipping release with unsupported tag: $tag"
    continue
  fi
  if [ -n "$releases_after" ]; then
    base_version=${tag#v}
    base_version=${base_version%%[-+]*}
    cutoff=${releases_after#v}
    if [ "$base_version" = "$cutoff" ] ||
       [ "$(printf '%s\n' "$cutoff" "$base_version" | sort -V | head -n 1)" != "$cutoff" ]; then
      echo "Skipping historical release: $tag"
      continue
    fi
  fi
  commit=$(git rev-parse --verify "refs/tags/${tag}^{commit}")
  cached_version="$cache_dir/.docs-cache/$tag/$commit"
  if [ ! -f "$cached_version/index.html" ]; then
    git worktree add --detach "$tag_dir" "$commit"
    cmake -S "$tag_dir/docs" -B "$scratch_dir/build-$tag"
    cmake --build "$scratch_dir/build-$tag" --target doxygen --parallel 2
    test -f "$scratch_dir/build-$tag/html/index.html"
    mkdir -p "$cached_version"
    cp -a "$scratch_dir/build-$tag/html/." "$cached_version/"
    git worktree remove --force "$tag_dir"
  fi
  mkdir -p "$site_dir/$tag"
  rsync -a --delete "$cached_version/" "$site_dir/$tag/"
  printf '    <li><a href="../%s/index.html">%s</a></li>\n' "$tag" "$tag" >> "$version_links"
done < "$release_list"

if [ -n "$historical_links" ]; then
  while IFS='|' read -r label url extra || [ -n "$label$url$extra" ]; do
    [ -n "$label$url$extra" ] || continue
    if [ -z "$label" ] || [[ ! "$url" =~ ^https?:// ]] || [ -n "$extra" ]; then
      echo "Invalid historical documentation link: $label|$url|$extra" >&2
      exit 1
    fi
    escaped_label=$(printf '%s' "$label" | escape_html)
    escaped_url=$(printf '%s' "$url" | escape_html)
    printf '    <li><a href="%s">%s</a></li>\n' "$escaped_url" "$escaped_label" >> "$version_links"
  done <<< "$historical_links"
fi

cat >> "$version_links" <<'EOF'
  </ul>
</section>
EOF

python3 - "$site_dir/latest/index.html" "$version_links" <<'PY'
import pathlib
import sys

index = pathlib.Path(sys.argv[1])
links = pathlib.Path(sys.argv[2]).read_text(encoding="utf-8")
html = index.read_text(encoding="utf-8")
marker = '<div class="contents">'
if html.count(marker) != 1:
    raise SystemExit("Expected one Doxygen contents section on the latest front page")
index.write_text(html.replace(marker, marker + "\n" + links, 1), encoding="utf-8")
PY

if [ -d "$cache_dir/.docs-cache" ]; then
  git -C "$cache_dir" add -- .docs-cache
  if ! git -C "$cache_dir" diff --cached --quiet; then
    git -C "$cache_dir" config user.name "github-actions[bot]"
    git -C "$cache_dir" config user.email "41898282+github-actions[bot]@users.noreply.github.com"
    git -C "$cache_dir" commit -m "Cache release documentation"
    git -C "$cache_dir" push origin HEAD:refs/heads/gh-pages
  fi
fi

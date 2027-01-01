#!/usr/bin/env python3
"""Bundle a Typst package according to typst.toml for typst/packages submission."""

from __future__ import annotations

import argparse
import fnmatch
import os
import posixpath
import re
import shutil
import subprocess
import sys
import tomllib
from pathlib import Path

SEMVER_RE = re.compile(r"^\d+\.\d+\.\d+$")
URI_SCHEME_RE = re.compile(r"^(?:[a-zA-Z][a-zA-Z0-9+.-]*:|//)")


def glob_to_regex(pattern: str) -> re.Pattern[str]:
    """Convert a .gitignore-style glob pattern (supporting **) into a regex."""
    i = 0
    n = len(pattern)
    out = ["^"]
    while i < n:
        c = pattern[i]
        if c == "*":
            if i + 1 < n and pattern[i + 1] == "*":
                if i + 2 < n and pattern[i + 2] == "/":
                    out.append("(?:.*/)?")
                    i += 3
                else:
                    out.append(".*")
                    i += 2
            else:
                out.append("[^/]*")
                i += 1
        elif c == "?":
            out.append("[^/]")
            i += 1
        elif c == "[":
            j = i + 1
            if j < n and pattern[j] in ("!", "^"):
                j += 1
            if j < n and pattern[j] == "]":
                j += 1
            while j < n and pattern[j] != "]":
                j += 1
            if j >= n:
                out.append(re.escape(c))
                i += 1
            else:
                cls = pattern[i + 1 : j]
                if cls.startswith("!"):
                    cls = "^" + cls[1:]
                out.append("[" + cls + "]")
                i = j + 1
        else:
            out.append(re.escape(c))
            i += 1
    out.append("$")
    return re.compile("".join(out))


def pattern_matches(rel_posix: str, raw_pattern: str) -> bool:
    """Match a POSIX relative file path against one .gitignore-style pattern."""
    pattern = raw_pattern.strip()
    if not pattern:
        return False

    dir_only = pattern.endswith("/")
    if dir_only:
        pattern = pattern.rstrip("/")

    anchored = pattern.startswith("/") or ("/" in pattern)
    pattern = pattern.lstrip("/")

    parts = rel_posix.split("/")
    ancestors = ["/".join(parts[:i]) for i in range(1, len(parts))]

    if anchored:
        regex = glob_to_regex(pattern)
        candidates = ancestors if dir_only else ancestors + [rel_posix]
        return any(regex.match(c) is not None for c in candidates)

    # Unanchored pattern matches any single path component (directory only if dir_only).
    candidates = parts[:-1] if dir_only else parts
    return any(fnmatch.fnmatchcase(c, pattern) for c in candidates)


def is_excluded(rel_posix: str, patterns: list[str]) -> bool:
    """Evaluate ordered exclude patterns (with optional ! negation) against rel_posix."""
    # Always exclude git internals and GitHub workflow metadata.
    top = rel_posix.split("/", 1)[0]
    if top in (".git", ".github"):
        return True

    excluded = False
    for raw in patterns:
        pat = raw.strip()
        if not pat or pat.startswith("#"):
            continue
        negated = pat.startswith("!")
        if negated:
            pat = pat[1:]
        if pattern_matches(rel_posix, pat):
            excluded = not negated
    return excluded


def list_repo_files(src: Path) -> list[str]:
    """Return sorted POSIX relative paths of tracked files in src."""
    try:
        proc = subprocess.run(
            ["git", "-C", str(src), "ls-files", "-z"],
            check=True,
            capture_output=True,
        )
        raw_paths = [p.decode("utf-8") for p in proc.stdout.split(b"\0") if p]
        return sorted(p for p in raw_paths if (src / p).is_file())
    except (FileNotFoundError, subprocess.CalledProcessError):
        files: list[str] = []
        for root, dirs, filenames in os.walk(src):
            dirs[:] = [d for d in dirs if d != ".git"]
            for filename in filenames:
                rel = (Path(root) / filename).relative_to(src).as_posix()
                files.append(rel)
        return sorted(files)


def rewrite_target(
    raw_target: str,
    is_image: bool,
    readme_rel: str,
    src_root: Path,
    included_files: set[str],
    repository: str,
    ref: str,
    rewrites: list[tuple[str, str]],
) -> str:
    """Rewrite a relative link target to a version-pinned GitHub URL if excluded."""
    if not repository:
        return raw_target

    trimmed = raw_target.strip()
    if not trimmed:
        return raw_target

    # Preserve optional title (e.g. `doc/manual.pdf "Manual"`) and angle brackets.
    angle_wrapped = trimmed.startswith("<") and ">" in trimmed
    if angle_wrapped:
        end_angle = trimmed.index(">")
        url_part = trimmed[1:end_angle]
        rest = trimmed[end_angle + 1 :]
    else:
        split_match = re.match(r"^(\S+)(.*)$", trimmed, re.DOTALL)
        if not split_match:
            return raw_target
        url_part, rest = split_match.group(1), split_match.group(2)

    if not url_part or url_part.startswith("#") or URI_SCHEME_RE.match(url_part):
        return raw_target

    # Split query/fragment so path resolution checks the actual filesystem target.
    suffix_match = re.search(r"[?#]", url_part)
    if suffix_match:
        path_only = url_part[: suffix_match.start()]
        suffix = url_part[suffix_match.start() :]
    else:
        path_only = url_part
        suffix = ""

    readme_dir = posixpath.dirname(readme_rel)
    resolved = posixpath.normpath(posixpath.join(readme_dir, path_only))
    if resolved.startswith("..") or resolved == ".":
        return raw_target

    # Only rewrite links pointing to files/dirs that exist in the source repo
    # but are not included in the published package directory.
    if resolved in included_files:
        return raw_target
    if not (src_root / resolved).exists():
        return raw_target

    kind = "raw" if is_image else "blob"
    new_url = f"{repository}/{kind}/{ref}/{resolved}{suffix}"
    rewrites.append((url_part, new_url))
    if angle_wrapped:
        return f"<{new_url}>{rest}"
    return f"{new_url}{rest}"


def rewrite_markdown_line(
    line: str,
    readme_rel: str,
    src_root: Path,
    included_files: set[str],
    repository: str,
    ref: str,
    rewrites: list[tuple[str, str]],
) -> str:
    """Rewrite inline Markdown links/images in a single non-fenced line."""
    out: list[str] = []
    i = 0
    n = len(line)

    while i < n:
        # Skip inline code spans (`...`).
        if line[i] == "`":
            ticks = 0
            while i + ticks < n and line[i + ticks] == "`":
                ticks += 1
            delim = "`" * ticks
            end = line.find(delim, i + ticks)
            if end != -1:
                out.append(line[i : end + ticks])
                i = end + ticks
                continue
            out.append(delim)
            i += ticks
            continue

        is_image = line[i] == "!" and i + 1 < n and line[i + 1] == "["
        if is_image or line[i] == "[":
            bracket_start = i + 1 if is_image else i
            # Find matching closing `]`, respecting nested brackets and inline code.
            depth = 0
            j = bracket_start
            while j < n:
                if line[j] == "\\" and j + 1 < n:
                    j += 2
                    continue
                if line[j] == "`":
                    ticks = 0
                    while j + ticks < n and line[j + ticks] == "`":
                        ticks += 1
                    end = line.find("`" * ticks, j + ticks)
                    if end != -1:
                        j = end + ticks
                        continue
                if line[j] == "[":
                    depth += 1
                elif line[j] == "]":
                    depth -= 1
                    if depth == 0:
                        break
                j += 1

            if j < n and depth == 0 and j + 1 < n and line[j + 1] == "(":
                # Find matching closing `)`, respecting nested parentheses.
                paren_start = j + 1
                p_depth = 0
                k = paren_start
                while k < n:
                    if line[k] == "\\" and k + 1 < n:
                        k += 2
                        continue
                    if line[k] == "(":
                        p_depth += 1
                    elif line[k] == ")":
                        p_depth -= 1
                        if p_depth == 0:
                            break
                    k += 1

                if k < n and p_depth == 0:
                    inner_text = line[bracket_start + 1 : j]
                    # Recursively process inner text (e.g. image inside badge link).
                    rewritten_inner = rewrite_markdown_line(
                        inner_text,
                        readme_rel,
                        src_root,
                        included_files,
                        repository,
                        ref,
                        rewrites,
                    )
                    target = line[paren_start + 1 : k]
                    rewritten_target = rewrite_target(
                        target,
                        is_image,
                        readme_rel,
                        src_root,
                        included_files,
                        repository,
                        ref,
                        rewrites,
                    )
                    prefix = "![" if is_image else "["
                    out.append(f"{prefix}{rewritten_inner}]({rewritten_target})")
                    i = k + 1
                    continue

        out.append(line[i])
        i += 1

    return "".join(out)


def rewrite_readme_links(
    content: str,
    readme_rel: str,
    src_root: Path,
    included_files: set[str],
    repository: str,
    ref: str,
) -> tuple[str, list[tuple[str, str]]]:
    """Rewrite excluded relative links in a Markdown file while skipping code fences."""
    rewrites: list[tuple[str, str]] = []
    lines = content.splitlines(keepends=True)
    result: list[str] = []
    in_fence: str | None = None

    for line in lines:
        stripped = line.lstrip(" ")
        fence_match = re.match(r"^(`{3,}|~{3,})", stripped)
        if fence_match:
            marker = fence_match.group(1)
            if in_fence is None:
                in_fence = marker[0] * len(marker)
            elif stripped.startswith(in_fence[0] * len(in_fence)) and stripped.strip() == in_fence[0] * len(stripped.strip()):
                in_fence = None
            result.append(line)
            continue

        if in_fence is not None:
            result.append(line)
        else:
            result.append(
                rewrite_markdown_line(
                    line,
                    readme_rel,
                    src_root,
                    included_files,
                    repository,
                    ref,
                    rewrites,
                )
            )

    return "".join(result), rewrites


def load_manifest(src: Path) -> dict:
    manifest_path = src / "typst.toml"
    if not manifest_path.is_file():
        sys.exit(f"Error: typst.toml not found in {src}")
    with manifest_path.open("rb") as f:
        data = tomllib.load(f)
    pkg = data.get("package")
    if not isinstance(pkg, dict):
        sys.exit("Error: [package] section missing in typst.toml")
    for field in ("name", "version", "entrypoint"):
        if not pkg.get(field):
            sys.exit(f"Error: package.{field} is missing in typst.toml")
    if not SEMVER_RE.match(pkg["version"]):
        sys.exit(
            f"Error: package.version '{pkg['version']}' is not valid X.Y.Z SemVer."
        )
    return pkg


def write_github_output(path: str, values: dict[str, str]) -> None:
    with open(path, "a", encoding="utf-8", newline="\n") as f:
        for key, value in values.items():
            f.write(f"{key}={value}\n")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--src", type=Path, default=Path("."), help="Package source directory")
    parser.add_argument("--dest", type=Path, help="Output directory for bundled package")
    parser.add_argument("--expected-tag", default="", help="Expected git tag (e.g. v0.2.2)")
    parser.add_argument("--branch", default="", help="Override release branch name")
    parser.add_argument("--meta-only", action="store_true", help="Only validate and output metadata")
    parser.add_argument("--github-output", default="", help="Path to $GITHUB_OUTPUT")
    args = parser.parse_args()

    src = args.src.resolve()
    pkg = load_manifest(src)
    name: str = pkg["name"]
    version: str = pkg["version"]
    entrypoint: str = pkg["entrypoint"]
    repository: str = str(pkg.get("repository", "")).rstrip("/")
    excludes: list[str] = list(pkg.get("exclude", []))

    expected_tag = f"v{version}"
    if args.expected_tag and args.expected_tag != expected_tag:
        sys.exit(
            f"Error: git tag '{args.expected_tag}' does not match "
            f"typst.toml version '{version}' (expected '{expected_tag}')."
        )

    for required in (entrypoint, "LICENSE", "README.md"):
        if not (src / required).is_file():
            sys.exit(f"Error: required file '{required}' not found in {src}")

    readme_text = (src / "README.md").read_text(encoding="utf-8")
    expected_import = f"@preview/{name}:{version}"
    if f"@preview/{name}:" in readme_text and expected_import not in readme_text:
        print(
            f"::warning::README.md mentions '@preview/{name}:' but not '{expected_import}'.",
            file=sys.stderr,
        )

    branch = args.branch.strip() or f"{name}-{version}"
    if args.github_output:
        write_github_output(
            args.github_output,
            {"name": name, "version": version, "branch": branch, "tag": expected_tag},
        )

    print(f"Package: {name}:{version} (branch: {branch})")

    if args.meta_only:
        return 0

    if not args.dest:
        sys.exit("Error: --dest is required unless --meta-only is set.")

    dest = args.dest.resolve()
    all_files = list_repo_files(src)
    included = [f for f in all_files if not is_excluded(f, excludes)]
    included_set = set(included)

    if dest.exists():
        shutil.rmtree(dest)
    dest.mkdir(parents=True, exist_ok=True)

    for rel in included:
        src_file = src / rel
        dst_file = dest / rel
        dst_file.parent.mkdir(parents=True, exist_ok=True)

        if re.fullmatch(r"README(?:\.[^/]+)?\.md", rel):
            raw_text = src_file.read_text(encoding="utf-8")
            rewritten, rewrites = rewrite_readme_links(
                raw_text,
                rel,
                src,
                included_set,
                repository,
                expected_tag,
            )
            dst_file.write_text(rewritten, encoding="utf-8", newline="\n")
            for old_link, new_link in rewrites:
                print(f"  [rewrite] {rel}: {old_link} -> {new_link}")
        else:
            shutil.copy2(src_file, dst_file)

    print(f"Bundled {len(included)} files into {dest}:")
    for rel in included:
        print(f"  - {rel}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

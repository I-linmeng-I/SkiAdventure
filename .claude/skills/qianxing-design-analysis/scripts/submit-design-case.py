#!/usr/bin/env python3
"""千星奇域策划案入库：用户一次性同意后，由 AI 自动开 PR。

两个去向（薄卡 + 全文两层）：
  * 归档仓（个人仓）—— 原文、完整评估与各案全文（可含未脱敏细节）：
    cases/<案例代号>/（YYYY-MM-DD-短名）、history/*.md。
  * 团队仓 miliastra/teamai-genshin —— 只放脱敏薄卡：docs/design-analysis/*、
    skills/design/qianxing-design-analysis/references/capability-table.md。

为什么自带 git + Gitea API，而不是用 `teamai push`：
  * teamai 0.23.2 的 push 只处理 skills/rules/env/agents/hooks/mcp，
    DocsHandler.pushItem 是空实现、scanLocalForPush 返回 []，docs 推不上去；
  * recall 只索引「所绑仓」的 docs/ learnings/ rules/ skills/（归档仓不在索引内），
    所以薄卡必须落到团队仓 main 才能被全队 `teamai recall` 检索到；细节留在归档仓，
    由薄卡里的指针按需取；
  * 团队仓 main 受保护，写入必须走分支 + PR。

本脚本只做搬运：内容由 AI 按落盘约定生成在 staging 目录里，脚本负责
clone → 覆盖文件 → 建分支 → 提交 → 推送 → 开 PR（幂等，可重跑）。

幂等语义：目标仓已有同名分支时，从 base 重新落一笔提交再 force-with-lease 覆盖，
不追加第二笔同名提交——团队仓 main 只能 rebase 合并，直线单提交才干净。

无写权限时自动走 fork：先探测目标仓 permissions.push，不可写就 fork 到 token 用户下，
推 fork、从 fork 开跨仓 PR（`--force-fork` 可强制演练该路径）。

用法：
  python3 scripts/submit-design-case.py --case-id <案例代号> --staging <staging 目录>
  python3 scripts/submit-design-case.py --case-id <案例代号> --staging <目录> --dry-run

staging 目录结构（相对各仓根的路径树，脚本不改内容）：
  <staging>/archive/   cases/<YYYY-MM-DD-短名>/{策划案.md,可行性分析.md,meta.yaml}
                       history/{handoff,analysis-history,user-corrections}.md（全文，可选）
  <staging>/team/      docs/design-analysis/*.md（薄卡，4~6 行/案）
                       skills/design/qianxing-design-analysis/references/capability-table.md

闸门：
  * 团队仓：「敏感标签 + 取值」形态 / --deny-list 词表 / cases/ 路径 / 单文件 > 5 MB → 拒绝；
    skills/ 下除 references/capability-table.md 以外的文件（= 改 skill 本体）
    → 只有维护者能提交，普通成员直接报错；
  * 归档仓：cases/ 下的一级目录必须是 YYYY-MM-DD-短名。

环境变量（与 teamai 的 Gitea 约定一致）：
  GITEA_URL                   例 http://lzxsvn:3000
  GITEA_TOKEN / GITEA_ACCESS_TOKEN / GITEA_PAT   具备 repo scope 的访问令牌

退出码：0 = 全部成功（或 dry-run）；1 = 有目标失败。
"""

from __future__ import annotations

import argparse
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

# ---------------------------------------------------------------- 默认配置

DEFAULT_ARCHIVE_REPO = os.environ.get(
    "DESIGN_CASE_ARCHIVE_REPO", "xwhsasd/miliastra-design-analysis"
)
DEFAULT_TEAM_REPO = os.environ.get("DESIGN_CASE_TEAM_REPO", "miliastra/teamai-genshin")
DEFAULT_TEAM_REVIEWERS = ["xwhsasd", "qinyuanj"]

# 团队仓内容必须脱敏：内置「敏感标签 + 取值」形态检测，命中即中止。
# 只匹配「标签：值」这种真的写了敏感信息的形态，避免把「去掉客户名」这类
# 规则说明本身误判；真实客户名/项目代号等再加 --deny-list 词表。
# 取值部分要求至少一个非空白、非省略号、非反引号的字符，免得规则说明里写的
# 「客户名：…」这种示例形态被当成真实数据。
_SENSITIVE_VALUE = r"[^\s`…]{1,}"
DEFAULT_DENY_PATTERNS = [
    r"客户名称?\s*[:：]\s*" + _SENSITIVE_VALUE,
    r"内部代号\s*[:：]\s*" + _SENSITIVE_VALUE,
    r"商业机密\s*[:：]\s*" + _SENSITIVE_VALUE,
    r"(?i)confidential\s*[:：]\s*" + _SENSITIVE_VALUE,
]

# 团队仓不接受原始策划案/完整评估目录
TEAM_FORBIDDEN_PREFIXES = ("cases/",)

MAX_FILE_BYTES = 5 * 1024 * 1024

# 归档仓 cases/<案例代号>/ 的命名：YYYY-MM-DD-短名
CASE_DIR_PATTERN = re.compile(r"\d{4}-\d{2}-\d{2}-[\w.\u4e00-\u9fff-]{1,60}")

# skill 本体只有维护者能改；普通成员唯一允许改的 skill 文件是能力速查表
SKILL_MAINTAINERS = ["xwhsasd", "qinyuanj"]
SKILL_MUTABLE_FILES = (
    "skills/design/qianxing-design-analysis/references/capability-table.md",
)
SKILL_WRITE_HINT = (
    "skill 本体（SKILL.md、scripts/**、references/ 下其他文件）只有维护者能改。"
    "普通成员请只提 references/capability-table.md（能力结论），"
    "内容细节写归档仓（cases/、history/）。"
)


# ---------------------------------------------------------------- 基础工具


class Fail(Exception):
    """可预期的失败：只打印 message，不打堆栈。"""


def log(msg: str = "") -> None:
    print(msg, flush=True)


def step(msg: str) -> None:
    print(f"  -> {msg}", flush=True)


def redact(text: str, secret: str | None) -> str:
    if secret and len(secret) >= 6:
        return text.replace(secret, "***")
    return text


def run(cmd: list[str], secret: str | None = None) -> str:
    """执行命令，失败抛 Fail（输出已脱敏）。"""
    proc = subprocess.run(
        cmd,
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
    )
    out = (proc.stdout or "") + (proc.stderr or "")
    if proc.returncode != 0:
        raise Fail(
            f"命令失败（exit {proc.returncode}）：{redact(' '.join(cmd), secret)}\n"
            f"{redact(out.strip(), secret)}"
        )
    return out


def git(clone: Path, *args: str, secret: str | None = None, check: bool = True) -> str:
    # safe.directory：本机存在「文件属主 != 当前用户」的情况，显式放行本次目标路径
    cmd = ["git", "-c", f"safe.directory={clone}", "-C", str(clone), *args]
    if not check:
        try:
            return run(cmd, secret=secret)
        except Fail:
            return ""
    return run(cmd, secret=secret)


def slug_ok(case_id: str) -> bool:
    return bool(re.fullmatch(r"[A-Za-z0-9._\-\u4e00-\u9fff]{2,80}", case_id))


# ---------------------------------------------------------------- Gitea API


class Gitea:
    def __init__(self, base_url: str, token: str) -> None:
        self.base = base_url.rstrip("/")
        self.token = token

    def _request(self, method: str, path: str, payload: dict | None = None) -> object:
        url = f"{self.base}/api/v1{path}"
        data = json.dumps(payload).encode("utf-8") if payload is not None else None
        req = urllib.request.Request(
            url,
            data=data,
            method=method,
            headers={
                "Authorization": f"token {self.token}",
                "Accept": "application/json",
                "Content-Type": "application/json",
            },
        )
        try:
            with urllib.request.urlopen(req, timeout=30) as resp:
                body = resp.read().decode("utf-8")
        except urllib.error.HTTPError as exc:
            detail = exc.read().decode("utf-8", "replace")[:300]
            raise Fail(f"Gitea API {method} {path} 失败：HTTP {exc.code} {detail}") from None
        except urllib.error.URLError as exc:
            raise Fail(f"Gitea API 不可达（{self.base}）：{exc.reason}") from None
        if not body.strip():
            return None
        try:
            return json.loads(body)
        except json.JSONDecodeError:
            raise Fail(f"Gitea API 返回非 JSON：{body[:200]}") from None

    def get(self, path: str) -> object:
        return self._request("GET", path)

    def post(self, path: str, payload: dict) -> object:
        return self._request("POST", path, payload)

    def default_branch(self, owner: str, repo: str) -> str:
        info = self.get(f"/repos/{owner}/{repo}")
        if isinstance(info, dict) and info.get("default_branch"):
            return str(info["default_branch"])
        return "main"

    def open_pr_url(self, owner: str, repo: str, head: str) -> str | None:
        query = urllib.parse.urlencode({"state": "open", "limit": "50"})
        prs = self.get(f"/repos/{owner}/{repo}/pulls?{query}")
        if not isinstance(prs, list):
            return None
        for pr in prs:
            if (pr.get("head") or {}).get("ref") == head:
                return str(pr.get("html_url") or "")
        return None

    def get_or_none(self, path: str) -> object:
        try:
            return self.get(path)
        except Fail:
            return None

    def can_push(self, owner: str, repo: str) -> bool:
        """该 token 对目标仓是否有写权限（决定直推还是走 fork）。"""
        info = self.get(f"/repos/{owner}/{repo}")
        perms = info.get("permissions") if isinstance(info, dict) else None
        if not isinstance(perms, dict) or "push" not in perms:
            raise Fail(f"无法确认对 {owner}/{repo} 的写权限（仓库 API 未返回 permissions）")
        return bool(perms["push"])

    def ensure_fork(self, owner: str, repo: str, login: str) -> str:
        """确保 login 名下有该仓的 fork，返回 fork owner（通常就是 login）。"""
        existing = self.get_or_none(f"/repos/{login}/{repo}")
        if isinstance(existing, dict) and existing.get("clone_url"):
            return login
        step(f"创建 fork {owner}/{repo} → {login}")
        self.post(f"/repos/{owner}/{repo}/forks", {})
        for _ in range(20):
            info = self.get_or_none(f"/repos/{login}/{repo}")
            if isinstance(info, dict) and info.get("clone_url"):
                return login
            time.sleep(1.0)
        raise Fail(f"fork {owner}/{repo} → {login} 后 20 秒内仍不可访问")

    def sync_fork(self, fork_owner: str, repo: str, branch: str) -> None:
        """把 fork 的 base 分支同步到上游；失败只告警（PR 可能多出无关差异）。"""
        try:
            self.post(f"/repos/{fork_owner}/{repo}/merge-upstream", {"branch": branch})
        except Fail as exc:
            step(f"（fork base 同步失败，PR 里可能多出无关差异：{exc}）")


def token_from_env() -> tuple[str, str]:
    base = os.environ.get("GITEA_URL")
    token = (
        os.environ.get("GITEA_TOKEN")
        or os.environ.get("GITEA_ACCESS_TOKEN")
        or os.environ.get("GITEA_PAT")
    )
    if not base:
        raise Fail("缺少 GITEA_URL，例：export GITEA_URL=http://lzxsvn:3000")
    if not token:
        raise Fail(
            "缺少 GITEA_TOKEN（别名 GITEA_ACCESS_TOKEN / GITEA_PAT），请先按团队约定导出。"
        )
    return base.rstrip("/"), token


# ---------------------------------------------------------------- 目标解析


class Target:
    """一个入库目标：clone 来源 + 可选的 Gitea PR 宿主。"""

    def __init__(self, name: str, spec: str, gitea: Gitea | None) -> None:
        self.name = name
        self.spec = spec
        self.gitea = gitea
        self.owner: str | None = None
        self.repo: str | None = None
        self.clone_url = spec

        if re.fullmatch(r"[\w.\-]+/[\w.\-]+", spec):
            if gitea is None:
                raise Fail(
                    f"{name} 目标写作 `{spec}`，但没有可用的 Gitea 配置"
                    "（需要 GITEA_URL / GITEA_TOKEN）。离线演练请传完整 URL 或本地路径。"
                )
            self.owner, self.repo = spec.split("/", 1)
            parsed = urllib.parse.urlparse(gitea.base)
            scheme = parsed.scheme or "http"
            self.clone_url = f"{scheme}://{parsed.netloc}/{self.owner}/{self.repo}.git"
        else:
            # 完整 URL / 本地路径：离线演练或自建远端，不创建 PR
            raw = spec[len("file://") :] if spec.startswith("file://") else spec
            if os.path.isabs(raw) or raw.startswith("/"):
                self.clone_url = Path(raw).as_uri()
            else:
                self.clone_url = spec
        self.pr_capable = self.owner is not None and self.repo is not None


def authed_url(clone_url: str, login: str, token: str) -> str:
    parsed = urllib.parse.urlparse(clone_url)
    if parsed.scheme not in ("http", "https"):
        return clone_url
    userinfo = urllib.parse.quote(login, safe="")
    password = urllib.parse.quote(token, safe="")
    netloc = f"{userinfo}:{password}@{parsed.netloc}"
    return urllib.parse.urlunparse(parsed._replace(netloc=netloc))


# ---------------------------------------------------------------- staging


def collect_files(root: Path) -> list[Path]:
    if not root.exists():
        return []
    files: list[Path] = []
    for path in sorted(root.rglob("*")):
        if path.is_dir() or ".git" in path.parts:
            continue
        if path.name in (".DS_Store", "Thumbs.db"):
            continue
        files.append(path)
    return files


def check_deny_list(files: list[Path], root: Path, terms: list[str]) -> None:
    patterns = [(p, re.compile(p)) for p in DEFAULT_DENY_PATTERNS]
    patterns += [(t, re.compile(re.escape(t))) for t in terms if t]
    hits: list[str] = []
    for path in files:
        try:
            text = path.read_text(encoding="utf-8", errors="ignore")
        except OSError:
            continue
        rel = path.relative_to(root).as_posix()
        for lineno, line in enumerate(text.splitlines(), 1):
            for label, pattern in patterns:
                if pattern.search(line):
                    hits.append(f"{rel}:{lineno} 命中「{label}」→ {line.strip()[:60]}")
    if hits:
        raise Fail(
            "团队仓内容未通过脱敏闸门：\n    "
            + "\n    ".join(hits)
            + "\n  请改成脱敏摘要；原文与完整评估请放 staging/archive/（归档仓）。"
        )


def check_team_paths(files: list[Path], root: Path) -> None:
    bad = [
        rel
        for rel in (p.relative_to(root).as_posix() for p in files)
        if rel.startswith(TEAM_FORBIDDEN_PREFIXES)
    ]
    if bad:
        raise Fail(
            "团队仓不接受原始策划案/完整评估目录（cases/）：\n    " + "\n    ".join(bad)
        )


def check_sizes(files: list[Path], root: Path) -> None:
    big = [
        f"{p.relative_to(root).as_posix()} ({p.stat().st_size // 1024} KB)"
        for p in files
        if p.stat().st_size > MAX_FILE_BYTES
    ]
    if big:
        raise Fail("以下文件超过 5 MB，请确认是否应入库：\n    " + "\n    ".join(big))


def protected_skill_files(files: list[Path], root: Path) -> list[str]:
    """staging 里改到 skill 本体的文件（= skills/ 下除能力速查表以外的文件）。"""
    return [
        rel
        for rel in (p.relative_to(root).as_posix() for p in files)
        if rel.startswith("skills/") and rel not in SKILL_MUTABLE_FILES
    ]


def check_skill_write(files: list[Path], root: Path, login: str) -> None:
    """skill 本体只有维护者能改；普通成员唯一允许改的 skill 文件是能力速查表。"""
    protected = protected_skill_files(files, root)
    if protected and login not in SKILL_MAINTAINERS:
        raise Fail(
            f"登录用户 {login} 不能改 skill 本体：\n    "
            + "\n    ".join(protected)
            + "\n  "
            + SKILL_WRITE_HINT
        )


def check_archive_case_dirs(files: list[Path], root: Path) -> None:
    """归档仓 cases/ 下的一级目录必须是 YYYY-MM-DD-短名。"""
    bad: set[str] = set()
    for path in files:
        rel = path.relative_to(root).as_posix()
        parts = rel.split("/")
        if len(parts) < 3 or parts[0] != "cases":
            continue  # cases/README.md 这类顶层文件放行
        if not CASE_DIR_PATTERN.fullmatch(parts[1]):
            bad.add(parts[1])
    if bad:
        raise Fail(
            "归档仓 cases/ 下的案例目录必须命名为 YYYY-MM-DD-短名：\n    "
            + "\n    ".join(sorted(bad))
            + "\n  例：cases/2026-09-20-love-letter/"
        )


def apply_tree(src_root: Path, files: list[Path], clone: Path) -> list[Path]:
    """把 staging 子树按相对路径覆盖进 clone，返回写入的相对路径。"""
    written: list[Path] = []
    binary_suffixes = (".png", ".jpg", ".jpeg", ".gif", ".webp", ".zip")
    for src in files:
        rel = src.relative_to(src_root)
        dest = clone / rel
        dest.parent.mkdir(parents=True, exist_ok=True)
        if src.suffix.lower() in binary_suffixes:
            shutil.copy2(src, dest)
        else:
            text = src.read_text(encoding="utf-8", errors="strict")
            if not text.endswith("\n"):
                text += "\n"
            dest.write_text(text, encoding="utf-8", newline="\n")
        written.append(rel)
    return written


# ---------------------------------------------------------------- 单个目标


def submit_target(
    *,
    target: Target,
    branch: str,
    base_branch: str | None,
    staging_root: Path,
    files: list[Path],
    title: str,
    case_id: str,
    reviewers: list[str],
    identity: tuple[str, str],
    pr_title_override: str,
    body_override: str,
    commit_message: str,
    dry_run: bool,
    keep_clone: bool,
    force_fork: bool = False,
) -> dict:
    rel_paths = [p.relative_to(staging_root).as_posix() for p in files]
    result: dict = {
        "target": target.name,
        "repo": target.spec,
        "branch": branch,
        "files": rel_paths,
        "pr_url": None,
        "status": "planned" if dry_run else "pending",
        "note": "",
    }

    if dry_run:
        result["note"] = "dry-run：未 clone、未推送、未开 PR"
        return result

    gitea = target.gitea
    login, token = identity

    if gitea is not None and target.pr_capable and not base_branch:
        base_branch = gitea.default_branch(target.owner or "", target.repo or "")
    base_branch = base_branch or "main"

    tmp_root = Path(tempfile.mkdtemp(prefix=f"design-case-{case_id}-"))
    clone = tmp_root / (target.repo or "repo")
    try:
        clone_url = authed_url(target.clone_url, login, token)

        # 没有写权限就自动 fork：推 fork + 从 fork 开跨仓 PR
        push_url = clone_url
        pr_head = branch
        if gitea is not None and target.pr_capable:
            if force_fork or not gitea.can_push(target.owner or "", target.repo or ""):
                if target.owner == login:
                    raise Fail(
                        f"{target.spec} 属于本账号却报告不可写，无法 fork 自己；"
                        "请检查 token 的 repo scope。"
                    )
                fork_owner = gitea.ensure_fork(target.owner or "", target.repo or "", login)
                step(f"（无写权限，走 fork {fork_owner}/{target.repo}）")
                gitea.sync_fork(fork_owner, target.repo or "", base_branch)
                push_url = authed_url(
                    f"{gitea.base}/{fork_owner}/{target.repo}.git", login, token
                )
                pr_head = f"{fork_owner}:{branch}"
                result["note"] = f"无写权限：推 fork {fork_owner}/{target.repo}，从 fork 开跨仓 PR"

        step(f"clone {target.spec}（base={base_branch}）")
        run(
            ["git", "clone", "--depth", "1", "--branch", base_branch, clone_url, str(clone)],
            secret=token,
        )

        # 幂等：远端已有同名分支时，从 base 重落一笔提交再覆盖（不追加第二笔同名提交）
        step(f"建分支 {branch}")
        fetched = git(
            clone,
            "fetch",
            "--depth",
            "1",
            push_url,
            f"refs/heads/{branch}",
            secret=token,
            check=False,
        )
        remote_tip = (
            git(clone, "rev-parse", "FETCH_HEAD", secret=token, check=False).strip()
            if fetched.strip()
            else ""
        )
        git(clone, "checkout", "-B", branch, secret=token)
        if remote_tip:
            step(f"（远端已有该分支 @{remote_tip[:8]}，重落提交后覆盖，保持直线单提交）")

        step(f"写入 {len(files)} 个文件")
        written = apply_tree(staging_root, files, clone)

        git(clone, "add", "-A", secret=token)
        staged = git(clone, "diff", "--cached", "--name-only", secret=token).strip()
        if not staged:
            result["status"] = "no-change"
            result["note"] = "内容与目标仓一致，无需提交"
            return result
        if remote_tip:
            # 重跑且内容没变：不要白推一笔空提交（否则每次重跑都改写分支 tip）
            changed = git(
                clone, "diff", "--cached", "--name-only", remote_tip, secret=token
            ).strip()
            if not changed:
                result["status"] = "no-change"
                result["note"] = f"内容与远端分支 {branch} 一致，无需提交"
                return result

        # 邮件兜底地址不能带端口（netloc 形如 host:port，会写出坏地址）
        host = urllib.parse.urlparse(target.clone_url).hostname or "gitea"
        email = f"{login}@users.noreply.{host}"
        message = commit_message or f"[design-case] {case_id}: {title}（{len(written)} 个文件）"
        git(
            clone,
            "-c",
            f"user.name={login}",
            "-c",
            f"user.email={email}",
            "commit",
            "-m",
            message,
            secret=token,
        )
        step(f"推送分支 {branch}")
        if remote_tip:
            git(
                clone,
                "push",
                f"--force-with-lease=refs/heads/{branch}:{remote_tip}",
                push_url,
                f"HEAD:refs/heads/{branch}",
                secret=token,
            )
        else:
            git(clone, "push", push_url, f"HEAD:refs/heads/{branch}", secret=token)
        result["status"] = "pushed"

        if not (gitea and target.pr_capable):
            result["note"] = "目标非 Gitea 仓（离线/自建远端）：分支已推送，未开 PR"
            return result

        checklist = (
            "- [ ] 内容已按约定脱敏（无客户名、未公开商业数据、原始策划案全文、本机绝对路径）"
            if target.name == "team"
            else "- [ ] 归档仓：仅原文与完整评估，访问范围符合预期"
        )
        auto_title = f"[design-case] {case_id}: {title}（{target.name}）"
        auto_body = "\n".join(
            [
                f"自动化入库（submit-design-case.py），分支 `{branch}`。",
                "",
                f"- 案例代号：`{case_id}`",
                f"- 目标：{target.name}",
                f"- 文件（{len(rel_paths)}）：",
                *[f"  - `{p}`" for p in rel_paths],
                "",
                "评审要点：",
                checklist,
            ]
        )
        try:
            pr = gitea.post(
                f"/repos/{target.owner}/{target.repo}/pulls",
                {
                    "head": pr_head,
                    "base": base_branch,
                    "title": pr_title_override or auto_title,
                    "body": body_override or auto_body,
                },
            )
            number = (pr or {}).get("number") if isinstance(pr, dict) else None
            pr_url = str((pr or {}).get("html_url") or "") if isinstance(pr, dict) else ""
            if reviewers and number:
                try:
                    gitea.post(
                        f"/repos/{target.owner}/{target.repo}/pulls/{number}/requested_reviewers",
                        {"reviewers": reviewers},
                    )
                except Fail as exc:
                    step(f"（评审人设置失败，可稍后在网页补：{exc}）")
            if not pr_url and number:
                pr_url = f"{gitea.base}/{target.owner}/{target.repo}/pulls/{number}"
            result["pr_url"] = pr_url or None
            result["status"] = "pr-created"
        except Fail as exc:
            existing = None
            try:
                existing = gitea.open_pr_url(target.owner or "", target.repo or "", branch)
            except Fail:
                pass
            if existing:
                result["pr_url"] = existing
                result["status"] = "pr-exists"
                result["note"] = "该分支已有打开的 PR，直接复用"
            else:
                result["status"] = "push-only"
                result["note"] = f"分支已推送，但开 PR 失败：{exc}"
        return result
    finally:
        if keep_clone:
            log(f"  （保留临时 clone：{tmp_root}）")
        else:
            shutil.rmtree(tmp_root, ignore_errors=True)


# ---------------------------------------------------------------- main


def parse_args(argv: list[str]) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="千星奇域策划案入库：归档仓 + 团队仓各开一个 PR（幂等）",
        formatter_class=argparse.RawDescriptionHelpFormatter,
    )
    parser.add_argument("--case-id", required=True, help="案例代号（字母/数字/-/_/中文，2~80 字）")
    parser.add_argument("--title", default="", help="案例标题（默认用案例代号）")
    parser.add_argument("--pr-title", default="", help="覆盖自动生成的 PR 标题（非案例场景用）")
    parser.add_argument("--body-file", default="", help="用该文件内容作为 PR 描述（覆盖自动生成的正文）")
    parser.add_argument("--commit-message", default="", help="提交信息（默认按案例自动生成；非案例场景用）")
    parser.add_argument("--staging", required=True, help="staging 目录（内含 archive/ 与 team/）")
    parser.add_argument(
        "--archive-repo",
        default=DEFAULT_ARCHIVE_REPO,
        help=f"归档仓：owner/repo、完整 URL 或本地路径（默认 {DEFAULT_ARCHIVE_REPO}）",
    )
    parser.add_argument(
        "--team-repo",
        default=DEFAULT_TEAM_REPO,
        help=f"团队仓：owner/repo、完整 URL 或本地路径（默认 {DEFAULT_TEAM_REPO}）",
    )
    parser.add_argument("--archive-branch", default="", help="归档仓分支名（默认 design-case/<案例代号>）")
    parser.add_argument("--team-branch", default="", help="团队仓分支名（默认 teamai/design-case/<案例代号>）")
    parser.add_argument("--archive-base", default="", help="归档仓目标分支（默认取仓库默认分支）")
    parser.add_argument("--team-base", default="", help="团队仓目标分支（默认取仓库默认分支）")
    parser.add_argument("--archive-reviewers", default="", help="归档仓评审人（逗号分隔，默认当前登录用户）")
    parser.add_argument(
        "--team-reviewers",
        default=",".join(DEFAULT_TEAM_REVIEWERS),
        help="团队仓评审人（逗号分隔）",
    )
    parser.add_argument("--only", choices=["archive", "team", "both"], default="both", help="只处理其中一个目标")
    parser.add_argument("--deny-list", default="", help="脱敏词表文件（每行一个词），叠加在内置「敏感标签+取值」检测之上")
    parser.add_argument("--skip-deny-list", action="store_true", help="跳过脱敏闸门检查（谨慎）")
    parser.add_argument("--dry-run", action="store_true", help="只打印计划，不 clone/推送/开 PR")
    parser.add_argument("--keep-clone", action="store_true", help="保留临时 clone 便于排查")
    parser.add_argument("--force-fork", action="store_true", help="即使有写权限也走 fork 流程（演练用）")
    parser.add_argument("--json", action="store_true", help="以 JSON 输出结果（供 AI 解析）")
    return parser.parse_args(argv)


def main(argv: list[str]) -> int:
    args = parse_args(argv)
    case_id = args.case_id.strip()
    title = (args.title or case_id).strip()

    if not slug_ok(case_id):
        log("案例代号非法：只允许字母/数字/-/_/中文，长度 2~80。")
        return 1

    staging = Path(args.staging).expanduser().resolve()
    if not staging.is_dir():
        log(f"staging 目录不存在：{staging}")
        return 1

    body_override = ""
    if args.body_file:
        body_path = Path(args.body_file).expanduser()
        if not body_path.is_file():
            log(f"PR 描述文件不存在：{body_path}")
            return 1
        body_override = body_path.read_text(encoding="utf-8").strip()

    archive_root = staging / "archive"
    team_root = staging / "team"
    archive_files = collect_files(archive_root)
    team_files = collect_files(team_root)

    if args.only in ("archive", "both") and not archive_files:
        log(f"staging/archive/ 为空：{archive_root}")
        return 1
    if args.only in ("team", "both") and not team_files:
        log(f"staging/team/ 为空：{team_root}")
        return 1

    try:
        if args.skip_deny_list:
            log("注意：已跳过脱敏闸门检查（--skip-deny-list）")
        else:
            terms: list[str] = []
            if args.deny_list:
                deny_path = Path(args.deny_list).expanduser()
                if not deny_path.is_file():
                    raise Fail(f"脱敏词表不存在：{deny_path}")
                terms += [
                    line.strip()
                    for line in deny_path.read_text(encoding="utf-8").splitlines()
                    if line.strip() and not line.strip().startswith("#")
                ]
            check_deny_list(team_files, team_root, terms)

        check_team_paths(team_files, team_root)
        check_sizes(archive_files, archive_root)
        check_sizes(team_files, team_root)
        check_archive_case_dirs(archive_files, archive_root)

        base_url, token = token_from_env()
        gitea: Gitea | None = Gitea(base_url, token)

        targets: list[tuple[Target, Path, list[Path], str, str, str]] = []
        if args.only in ("archive", "both"):
            targets.append(
                (
                    Target("archive", args.archive_repo, gitea),
                    archive_root,
                    archive_files,
                    args.archive_branch or f"design-case/{case_id}",
                    args.archive_base,
                    f"归档原文与完整评估：{title}",
                )
            )
        if args.only in ("team", "both"):
            targets.append(
                (
                    Target("team", args.team_repo, gitea),
                    team_root,
                    team_files,
                    args.team_branch or f"teamai/design-case/{case_id}",
                    args.team_base,
                    f"脱敏摘要：{title}",
                )
            )

        # 只有要开 PR 时才需要联网确认登录用户；离线/本地路径演练不打扰 Gitea
        login = "teamai"
        identity_known = not args.dry_run and any(t.pr_capable for t, *_ in targets)
        if identity_known:
            me = gitea.get("/user")
            if isinstance(me, dict) and me.get("login"):
                login = str(me["login"])

        # skill 本体只有维护者能改（普通成员只能改 references/capability-table.md）
        if team_files and args.only in ("team", "both"):
            if identity_known:
                check_skill_write(team_files, team_root, login)
            for rel in protected_skill_files(team_files, team_root):
                log(f"    注意：本次改动 skill 本体（非维护者会被脚本拒绝）：{rel}")

        archive_target = next((t for t, *_ in targets if t.name == "archive"), None)
        archive_default = (
            [archive_target.owner]
            if archive_target and archive_target.owner and archive_target.owner != login
            else []
        )
        # Gitea 不允许 PR 发起人给自己设评审人，这里统一剔除
        reviewers_by_target = {
            "archive": [
                r for r in ([r.strip() for r in args.archive_reviewers.split(",") if r.strip()] or archive_default)
                if r != login
            ],
            "team": [
                r for r in [r.strip() for r in args.team_reviewers.split(",") if r.strip()]
                if r != login
            ],
        }

        log(f"案例：{case_id}（{title}）{'  [dry-run]' if args.dry_run else ''}")
        results = []
        for target, root, files, branch, base, pr_title in targets:
            log(f"\n[{target.name}] {target.spec}")
            for rel in (p.relative_to(root).as_posix() for p in files):
                log(f"    · {rel}")
            res = submit_target(
                target=target,
                branch=branch,
                base_branch=base or None,
                staging_root=root,
                files=files,
                title=pr_title,
                case_id=case_id,
                reviewers=reviewers_by_target[target.name],
                identity=(login, token),
                pr_title_override=args.pr_title.strip(),
                body_override=body_override,
                commit_message=args.commit_message.strip(),
                dry_run=args.dry_run,
                keep_clone=args.keep_clone,
                force_fork=args.force_fork,
            )
            results.append(res)
            if res["pr_url"]:
                log(f"    PR：{res['pr_url']}")
            elif res["note"]:
                log(f"    {res['note']}")

        if args.json:
            log(
                json.dumps(
                    {"case_id": case_id, "dry_run": args.dry_run, "results": results},
                    ensure_ascii=False,
                    indent=2,
                )
            )
        else:
            log("\n完成：" + "，".join(f"{r['target']}={r['status']}" for r in results))
            if not args.dry_run:
                log("用户只需在 Gitea 上评审合并；合并后跑 `teamai pull` 让 recall 生效。")

        failed = [r for r in results if r["status"] == "push-only"]
        return 1 if failed else 0
    except Fail as exc:
        log(f"\n失败：{exc}")
        return 1
    except KeyboardInterrupt:
        log("\n已中断。")
        return 130


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))

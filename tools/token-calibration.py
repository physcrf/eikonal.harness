#!/usr/bin/env python3
"""token-calibration.py --- measure DeepSeek token usage for the estimator fixture.

    python3 tools/token-calibration.py            # measure and print the table
    python3 tools/token-calibration.py --write    # also rewrite the fixture
    python3 tools/token-calibration.py --help

The script sends one small request per sample to DeepSeek's Messages endpoint,
the protocol the harness uses by default, and records the provider's prompt
usage.  The total prompt tokens are `input_tokens + cache_read_input_tokens +
cache_creation_input_tokens`; DeepSeek reports the first bucket uncached and the
other two separately, so a cache hit does not change the total.

The API key is never written or printed.  It comes from DEEPSEEK_API_KEY when
that is set, otherwise from `refs.DEEPSEEK_API_KEY` in ~/.dsh/.credentials.yaml.
The fixture is `fixtures/token-calibration.sexp`, the same checked-in input and
output the token-meter tests read.  Re-measuring is deliberate: a changed
fixture is a new calibration and should be reviewed with the estimator that
quotes it.
"""
from __future__ import annotations

import base64
import hashlib
import json
import os
import sys
import urllib.error
import urllib.request

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
FIXTURE = os.path.join(ROOT, "fixtures", "token-calibration.sexp")
IMAGE = os.path.join(ROOT, "fixtures", "wire", "tiny.png")
URL = "https://api.deepseek.com/anthropic/v1/messages"
MODEL = "deepseek-flash"
VERSION = "2023-06-01"

IMAGE_BYTES = open(IMAGE, "rb").read()
ATTACHMENT_ID = "sha256:" + hashlib.sha256(IMAGE_BYTES).hexdigest()
HEX_DIGEST = ATTACHMENT_ID.split(":", 1)[1]


class Sym:
    """One keyword symbol in the S-expression fixture."""

    def __init__(self, name: str):
        self.name = name


def K(name: str) -> Sym:
    return Sym(name)


def sexp(value) -> str:
    """VALUE in the reader's syntax, with strings written verbatim.

    Newlines stay literal because Common Lisp's reader does not interpret a
    backslash-n escape the way JSON does; only quote and backslash need the
    reader's own escape.
    """
    if isinstance(value, Sym):
        return ":" + value.name
    if isinstance(value, bool):
        return "t" if value else "nil"
    if value is None:
        return "nil"
    if isinstance(value, str):
        return '"' + value.replace("\\", "\\\\").replace('"', '\\"') + '"'
    if isinstance(value, int):
        return str(value)
    if isinstance(value, dict):
        return "(" + " ".join(":" + key + " " + sexp(item)
                              for key, item in value.items()) + ")"
    if isinstance(value, list):
        return "(" + " ".join(sexp(item) for item in value) + ")"
    raise TypeError(f"no S-expression spelling for {type(value).__name__}")


def credentials_path() -> str:
    return os.environ.get("HARNESS_CREDENTIALS", os.path.expanduser("~/.dsh/.credentials.yaml"))


def read_api_key() -> str:
    """The provider key, from the environment or the DSH credential refs.

    No error path includes the file's content, and the value never reaches
    standard output.
    """
    key = os.environ.get("DEEPSEEK_API_KEY")
    if key and key.strip():
        return key.strip()
    path = credentials_path()
    try:
        lines = open(path, encoding="utf-8").read().splitlines()
    except OSError as error:
        raise SystemExit(f"token-calibration: cannot read {path}: {error.strerror}")
    in_refs = False
    for line in lines:
        if line.startswith("refs:"):
            in_refs = True
            continue
        if in_refs and line and not line.startswith((" ", "\t")):
            break
        if in_refs and line.startswith((" ", "\t")):
            name, _, value = line.strip().partition(":")
            if name == "DEEPSEEK_API_KEY":
                value = value.strip()
                if len(value) >= 2 and value[0] == value[-1] and value[0] in "\"'":
                    value = value[1:-1]
                if value:
                    return value
    raise SystemExit(
        "token-calibration: DEEPSEEK_API_KEY is not set and refs.DEEPSEEK_API_KEY "
        f"was not found in {path}")


def post(key: str, messages, tools=None, system=None) -> dict:
    body = {
        "model": MODEL,
        "max_tokens": 1,
        "thinking": {"type": "disabled"},
        "messages": messages,
    }
    if tools is not None:
        body["tools"] = tools
    if system is not None:
        body["system"] = system
    request = urllib.request.Request(
        URL,
        data=json.dumps(body, ensure_ascii=False).encode("utf-8"),
        headers={
            "content-type": "application/json",
            "accept": "application/json",
            "x-api-key": key,
            "anthropic-version": VERSION,
        },
        method="POST",
    )
    try:
        with urllib.request.urlopen(request, timeout=120) as response:
            payload = json.load(response)
    except urllib.error.HTTPError as error:
        detail = error.read().decode("utf-8", "replace")[:300]
        raise SystemExit(
            f"token-calibration: provider answered HTTP {error.code}: {detail}")
    usage = payload.get("usage") or {}
    return {
        "input-tokens": int(usage.get("input_tokens", 0)),
        "cache-read-tokens": int(usage.get("cache_read_input_tokens", 0)),
        "cache-write-tokens": int(usage.get("cache_creation_input_tokens", 0)),
        "total-prompt-tokens": int(usage.get("input_tokens", 0))
        + int(usage.get("cache_read_input_tokens", 0))
        + int(usage.get("cache_creation_input_tokens", 0)),
    }


def text_block(text: str) -> dict:
    return {"type": K("text"), "text": text}


def user_message(blocks):
    return {"role": K("user"), "blocks": list(blocks)}


def wire_user(blocks):
    return {"role": "user", "content": [
        {"type": "text", "text": block["text"]} for block in blocks]}


def wire_tools(tools):
    return [{"name": tool["name"],
             "description": tool["description"],
             "input_schema": tool["parameters"]} for tool in tools]


# ---------------------------------------------------------------------------
# Text samples: one user message with one text block.
# ---------------------------------------------------------------------------

TEXT_SAMPLES = [
    ("prose-english-1", K("prose"),
     "The quick brown fox jumps over the lazy dog. In a small village near the river, "
     "people gathered every morning to exchange news about the weather, the harvest, "
     "and the roads that connected them to the market. Although the winter had been "
     "unusually long, the first warm days arrived in early April and the fields began "
     "to turn green again."),
    ("prose-english-2", K("prose"),
     "Tokenization splits text into subword units. A language model reads those units, "
     "not characters. Common words are usually a single token, while rare words are "
     "split into several pieces. This matters for budgeting: a fixed four characters "
     "per token rule overestimates Chinese text and underestimates dense code."),
    ("prose-english-3", K("prose"),
     "When the user asks for a summary, the assistant should read the relevant files "
     "first and then answer concisely. If a command fails, report the error instead of "
     "pretending that it succeeded. The work is done only when the tests pass and the "
     "diff is reviewed."),
    ("code-python", K("code"),
     "import json\nimport sys\n\n\n"
     "def load_config(path):\n"
     "    with open(path, \"r\", encoding=\"utf-8\") as handle:\n"
     "        data = json.load(handle)\n"
     "    if not isinstance(data, dict):\n"
     "        raise ValueError(\"config must be an object\")\n"
     "    return data\n\n\n"
     "def main(argv):\n"
     "    config = load_config(argv[1])\n"
     "    for key, value in sorted(config.items()):\n"
     "        print(f\"{key}={value}\")\n\n\n"
     "if __name__ == \"__main__\":\n"
     "    main(sys.argv)\n"),
    ("code-lisp", K("code"),
     "(defun estimate-message (message)\n"
     "  (if (eq (message-role message) :system)\n"
     "      (estimate-system-message message)\n"
     "      (+ (estimate-content (message-content message)) +role-overhead+)))\n"),
    ("json-structure-1", K("json"),
     '{"session": {"id": "20261215-084759-6056", "status": "open", "turns": 3, '
     '"usage": {"input_tokens": 1234, "output_tokens": 567, "cache_read_tokens": 8901}}, '
     '"events": [{"seq": 0, "type": "user/message", "text": "list the files in the current directory"}, '
     '{"seq": 1, "type": "assistant/message", "text": "I will call the tool."}]}'),
    ("json-structure-2", K("json"),
     '{"tasks": [{"id": "read-one-file", "prompt": "Read README.md and tell me the first line.", '
     '"expect": {"answer_contains": "first line hello", "tools": ["fs_read"]}}, '
     '{"id": "edit-one-line", "prompt": "Change the first line of README.md to hello.", '
     '"expect": {"file_contains": ["README.md", "hello"]}}], '
     '"meta": {"model": "deepseek-flash", "temperature": 0, "seed": 42}}'),
    ("chinese-1", K("chinese"),
     "今天的主要任务是检查令牌计量是否准确。我们用真实接口的用量数据来校准估算器，"
     "并且把样本和测量结果一起保存到仓库里，方便以后重复运行和比较。"),
    ("chinese-2", K("chinese"),
     "压缩触发依赖当前会话的估算令牌数。如果估算偏差太大，长对话会在接近上下文上限时"
     "才压缩，或者在还有很多空间时提前压缩。因此需要用真实 provider usage 来校准中文、"
     "代码和结构化内容的密度。"),
    ("mixed-script-1", K("mixed"),
     "请把 README.md 里的 version 1.0.0 改成 2.0.0，然后运行 python3 test_add.py "
     "确认所有测试都通过。"),
    ("mixed-script-2", K("mixed"),
     "把 config.json 和 README.md 里的版本号 1.0.0 都改成 2.0.0，其他数字不要动。"),
    ("markdown", K("prose"),
     "# Token calibration\n\nThis document records sample inputs and the provider usage "
     "measured for them.\n\n- English prose\n- Chinese text\n- Python and Lisp code\n"
     "- JSON structures\n\nThe estimator is calibrated against these figures, and the "
     "test suite checks the error bound.\n"),
    ("file-paths", K("structured"),
     "/home/crf/.quicklisp/local-projects/eikonal.harness/native/token-meter/src/estimate.lisp\n"
     "/home/crf/.quicklisp/local-projects/eikonal.harness/native/token-meter/tests/suite.lisp\n"
     "/home/crf/.quicklisp/local-projects/eikonal.harness/docs/token-calibration.sexp\n"),
    ("tool-arguments-json", K("structured"),
     '{"path": "/home/crf/.quicklisp/local-projects/eikonal.harness/README.md", '
     '"offset": 1, "limit": 80}'),
    # Long unbroken identifiers tokenize near one token per two characters, not
    # one token per word; these two samples are what the dense-run weight fits.
    ("hex-digest-64", K("structured"), HEX_DIGEST),
    ("sha256-prefixed-digest", K("structured"), ATTACHMENT_ID),
]

MESSAGE_BLOCKS_SAMPLE = (
    "message-blocks", K("structured"),
    [text_block(
        "When the user asks for a summary, the assistant should read the relevant files "
        "first and then answer concisely. If a command fails, report the error instead of "
        "pretending that it succeeded."),
     text_block(
        "def add(a, b):\n    return a + b\n\n\n"
        "def main():\n    total = 0\n    for value in [1, 2, 3, 4, 5]:\n"
        "        total += add(value, value)\n    print(\"total:\", total)\n")]
)

SYSTEM_SAMPLE = (
    "system-plus-user",
    "You are a careful coding assistant. Read the relevant files before editing, keep "
    "the diff small, and run the tests after every change. Report any command failure "
    "instead of assuming it succeeded.",
    [text_block("Summarize the repository layout in one sentence.")]
)

TOOL_RESULT_TEXT = (
    "README.md\n"
    "=========\n\n"
    "This checkout is a Common Lisp port of the DeepSeek harness. The core systems live "
    "under native/, the boot entry points under boot/, and the evaluation scripts under "
    "eval/. Run ./run-tests.sh to execute every test system.\n\n"
    "The token meter prices the current conversation surface and folds durable session "
    "events into the context pressure projections. Provider usage remains the "
    "authoritative anchor for a completed request.\n"
)

TOOL_CALL_SAMPLE = {
    "id": "tool-call-roundtrip",
    "messages": [
        user_message([text_block("Read the first 80 lines of README.md and summarize them.")]),
        {"role": K("assistant"),
         "blocks": [{"type": K("tool-call"), "id": "call-1", "name": "fs_read",
                     "arguments": '{"path":"README.md","offset":1,"limit":80}'}]},
        {"role": K("tool"), "tool-call-id": "call-1",
         "blocks": [text_block(TOOL_RESULT_TEXT)]},
    ],
}

TOOLS_READ = {
    "name": "fs_read",
    "description": "Read a file from the workspace.",
    "parameters": {"type": "object", "properties": {
        "path": {"type": "string",
                 "description": "File path relative to the workspace root."},
        "offset": {"type": "integer", "description": "First line to return."},
        "limit": {"type": "integer", "description": "Maximum number of lines to return."}},
        "required": ["path"]},
}
TOOLS_BASH = {
    "name": "bash",
    "description": "Run a shell command in the workspace sandbox.",
    "parameters": {"type": "object", "properties": {
        "command": {"type": "string", "description": "The shell command to run."}},
        "required": ["command"]},
}
TOOLS_SEVEN = [
    {"name": f"tool{i}",
     "description": f"Do thing number {i} in the workspace.",
     "parameters": {"type": "object", "properties": {
         "path": {"type": "string", "description": "A path"}}}}
    for i in range(7)
]

TOOLS_SAMPLES = [
    ("tool-schema-two", [TOOLS_READ, TOOLS_BASH]),
    ("tool-schema-seven", TOOLS_SEVEN),
]


def main(argv) -> int:
    write = "--write" in argv
    if any(argument in ("-h", "--help") for argument in argv):
        print(__doc__.strip())
        return 0
    unknown = [argument for argument in argv if argument not in ("--write",)]
    if unknown:
        raise SystemExit(f"token-calibration: unknown argument {unknown[0]}")
    key = read_api_key()
    samples = []

    def record_text(sample):
        usage = post(key, [wire_user(sample["blocks"])])
        sample["provider-usage"] = usage
        sample["expected-content-tokens"] = usage["total-prompt-tokens"] - 3
        samples.append(sample)

    for name, category, text in TEXT_SAMPLES:
        record_text({"id": name, "kind": K("text"), "category": category,
                     "blocks": [text_block(text)]})

    # message-blocks: one user message with two text blocks.
    name, category, blocks = MESSAGE_BLOCKS_SAMPLE
    record_text({"id": name, "kind": K("text"), "category": category,
                 "blocks": blocks})

    # system-plus-user: top-level system string plus one user message.
    name, system, blocks = SYSTEM_SAMPLE
    usage = post(key, [wire_user(blocks)], system=system)
    samples.append({"id": name, "kind": K("system"), "system": system,
                    "blocks": blocks, "provider-usage": usage})

    # tool-call-roundtrip: assistant tool_use and a tool_result turn.
    wire_messages = []
    for message in TOOL_CALL_SAMPLE["messages"]:
        role = message["role"].name
        if role == "user":
            wire_messages.append(wire_user(message["blocks"]))
        elif role == "assistant":
            content = []
            for block in message["blocks"]:
                if block["type"].name == "tool-call":
                    content.append({"type": "tool_use", "id": block["id"],
                                    "name": block["name"],
                                    "input": json.loads(block["arguments"])})
                else:
                    content.append({"type": "text", "text": block["text"]})
            wire_messages.append({"role": "assistant", "content": content})
        else:
            content = [{"type": "text", "text": block["text"]}
                       for block in message["blocks"]]
            wire_messages.append({
                "role": "user",
                "content": [{"type": "tool_result",
                             "tool_use_id": message["tool-call-id"],
                             "content": content}]})
    usage = post(key, wire_messages)
    samples.append({"id": TOOL_CALL_SAMPLE["id"], "kind": K("tool-call"),
                    "messages": TOOL_CALL_SAMPLE["messages"],
                    "provider-usage": usage})

    # tool schemas: one user message plus a tools array.
    for name, tools in TOOLS_SAMPLES:
        usage = post(key, [wire_user([text_block("Which tools can read a file?")])],
                     tools=wire_tools(tools))
        samples.append({"id": name, "kind": K("tools"),
                        "blocks": [text_block("Which tools can read a file?")],
                        "tools": tools, "provider-usage": usage})

    # image: the handle text alone and the same handle text before the image.
    image_bytes = IMAGE_BYTES
    attachment_id = ATTACHMENT_ID
    width = height = 2
    handle = (f"Image {attachment_id}; request preview {width}x{height}px. "
              "It may be resized or re-encoded; source dimensions, format, and byte "
              "size may differ.")
    image = {"attachment-id": attachment_id, "media-type": "image/png",
             "bytes": len(image_bytes), "width": width, "height": height}
    reference = json.dumps({"type": "image", "attachment": {
        "attachment-id": attachment_id, "media-type": "image/png",
        "bytes": len(image_bytes), "width": width, "height": height}},
        separators=(",", ":"), ensure_ascii=False)
    handle_usage = post(key, [wire_user([text_block(handle)])])
    image_usage = post(key, [{"role": "user", "content": [
        {"type": "text", "text": handle},
        {"type": "image", "source": {
            "type": "base64", "media_type": "image/png",
            "data": base64.b64encode(image_bytes).decode("ascii")}}]}])
    samples.append({"id": "image-tiny-png", "kind": K("image"),
                    "image": image, "handle-text": handle,
                    "provider-usage": image_usage,
                    "handle-only-usage": handle_usage})
    reference_usage = post(key, [wire_user([text_block(reference)])])
    samples.append({"id": "image-reference-json", "kind": K("image-reference"),
                    "image": image, "reference-text": reference,
                    "provider-usage": reference_usage,
                    "expected-content-tokens":
                        reference_usage["total-prompt-tokens"] - 3})

    fixture = {
        "version": 1,
        "model": MODEL,
        "endpoint": URL,
        "protocol": K("messages"),
        "measured-at": "2026-12-15",
        "measurement": "total prompt tokens = input_tokens + cache_read_input_tokens "
                       "+ cache_creation_input_tokens",
        "request-framing-tokens": 3,
        "calibration": {
            "formula-version": 1,
            "text": {"cjk-hundredths": 53, "word-hundredths": 117,
                     "dense-character-hundredths": 57,
                     "punctuation-hundredths": 60, "script-switch-hundredths": 90},
            "framing": {"block-overhead": 1, "role-overhead": 1,
                        "system-role-overhead": 1},
            "tool-call": {"overhead": 26, "argument-key-tokens": 14,
                          "scalar-base-tokens": 16, "array-base-tokens": 14,
                          "nested-key-tokens": 2, "nested-object-base-tokens": 2,
                          "array-value-base-tokens": 2, "literal-tokens": 2},
            "tool-schema": {"overhead": 209, "density-hundredths": 77},
        },
        "samples": samples,
    }

    for sample in samples:
        usage = sample["provider-usage"]
        print(f"{sample['id']:24} total={usage['total-prompt-tokens']:5} "
              f"input={usage['input-tokens']:5} "
              f"cache_read={usage['cache-read-tokens']:5} "
              f"cache_write={usage['cache-write-tokens']:5}")

    if write:
        document = (
            ";;;; token-calibration.sexp --- provider usage measured by "
            "tools/token-calibration.py.\n"
            ";;;;\n"
            ";;;; Checked-in calibration input for the native token-meter estimator.\n"
            ";;;; Do not hand-edit; re-measure with:\n"
            ";;;;\n"
            ";;;;   python3 tools/token-calibration.py --write\n"
            ";;;;\n"
            ";;;; Every provider total is input_tokens + cache_read_input_tokens +\n"
            ";;;; cache_creation_input_tokens.  The token-meter package's tests\n"
            ";;;; compare the estimator against these figures and check the\n"
            ";;;; :calibration plist against the estimator's constants.\n\n"
            + sexp(fixture) + "\n")
        with open(FIXTURE, "w", encoding="utf-8") as stream:
            stream.write(document)
        print(f"token-calibration: wrote {FIXTURE}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))

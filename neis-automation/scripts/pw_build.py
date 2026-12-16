"""Playwright run_code용 스크립트에 설정을 넣어 작업 폴더의 .playwright-mcp/에 만든다.

사용: python pw_build.py <스크립트.js> '<설정 JSON>' [출력 이름]
  스크립트 안의 `null/*CFG*/` 자리에 설정을, `/*LIB*/` 자리에 pw_lib.js를 넣는다.
  출력한 경로를 browser_run_code_unsafe의 filename에 준다. 작업 폴더에서 실행한다
  (run_code는 작업 폴더 밖 파일을 읽지 못한다).
"""
import json
import pathlib
import sys


def build(script: pathlib.Path, cfg: dict) -> str:
    src = script.read_text(encoding="utf-8")
    if src.count("null/*CFG*/") != 1:
        raise SystemExit(f"설정 자리(null/*CFG*/)가 하나가 아닙니다: {script.name}")
    lib = pathlib.Path(__file__).with_name("pw_lib.js").read_text(encoding="utf-8")
    src = src.replace("null/*CFG*/", json.dumps(cfg, ensure_ascii=False))
    return src.replace("/*LIB*/", lib)


if __name__ == "__main__":
    sys.stdout.reconfigure(encoding="utf-8")
    if len(sys.argv) < 3:
        raise SystemExit(__doc__)
    script = pathlib.Path(sys.argv[1])
    text = build(script, json.loads(sys.argv[2]))
    out = pathlib.Path(".playwright-mcp") / ((sys.argv[3] if len(sys.argv) > 3 else script.stem) + ".js")
    out.parent.mkdir(exist_ok=True)
    out.write_text(text, encoding="utf-8")
    print(out.as_posix())

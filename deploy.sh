#!/bin/bash
# telegram-mcp 배포 — 빌드는 k3s CI(shared-ci), 반영은 gitops(Flux). 로컬·서버 Docker 를 쓰지 않는다.
# 흐름: HEAD 를 gitd(codescent/docker-telegram-mcp)의 codescent-v2 로 push → CI 결과 «태그@digest» → bump.sh → 두 인스턴스 rollout 확인.
# - origin(GitHub fork)에는 push 하지 않는다 — fork 에 올리는 것은 따로 한다.
# - 인스턴스는 Recreate 다(텔레그램 세션 문자열을 두 파드가 동시에 쓰면 AUTH_KEY_DUPLICATED 로 무효) — 인스턴스당 약 1~2분 끊긴다.
# - 세션 문자열·API 키는 gitops 의 SOPS Secret(shared-ai-telegram-mcp-{1,2}-env)이 정본이다.
# - 사용법: ./deploy.sh        필요: 워크스페이스 tools/gitops-image/{ci-image.sh,bump.sh}, kubectl+${KUBECONFIG:-~/.kube/cs-infra-read.yaml}
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd -P)"   # -P: 워크스페이스 docker/ 심링크로 불러도 실체 경로(저장소 옆 폴더 기준)가 나온다
REG="registry.codescent.biz"
WS="${CS_WORKSPACE:-$(cd "$SCRIPT_DIR/.." && pwd)/codescent-claude-workspace}"
CI_IMAGE="$WS/tools/gitops-image/ci-image.sh"
BUMP="${GITOPS_BUMP:-$WS/tools/gitops-image/bump.sh}"
KCFG="${KUBECONFIG:-$HOME/.kube/cs-infra-read.yaml}"
[ -x "$CI_IMAGE" ] && [ -x "$BUMP" ] || { echo "ERROR: ci-image.sh·bump.sh 를 찾지 못했다 — CS_WORKSPACE 로 워크스페이스 폴더를 준다." >&2; exit 1; }

IMG="$("$CI_IMAGE" telegram-mcp "$SCRIPT_DIR" git@raspberrypi:codescent/docker-telegram-mcp.git codescent-v2 | tail -1)"
echo "==> gitops 이미지 태그 반영: $IMG"
"$BUMP" telegram-mcp "$IMG"

if command -v kubectl >/dev/null 2>&1 && [ -f "$KCFG" ]; then
  echo "==> rollout 확인(최대 약 6분)"
  for name in telegram-mcp-codescent telegram-mcp-isdnetworks; do
    for _ in $(seq 1 36); do
      cur="$(kubectl --kubeconfig "$KCFG" -n shared-ai get deploy "$name" -o jsonpath='{.spec.template.spec.containers[0].image}')"
      [ "$cur" = "$REG/telegram-mcp:$IMG" ] && break
      sleep 10
    done
    kubectl --kubeconfig "$KCFG" -n shared-ai rollout status "deploy/$name" --timeout=240s
  done
else
  echo "(kubectl·kubeconfig 가 없어 rollout 확인은 건너뜀 — kubectl -n shared-ai get pods 로 보면 된다)"
fi

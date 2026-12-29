#!/bin/bash
# 사이트·공증 서버 감시. 문제 있으면 ntfy 로 폰 알림. 대상 주소는 저장소 비밀값에서 읽음.
#   SITE_URL      예: https://example.app/          (200 이어야 정상)
#   HEALTH_URL    예: https://example.app/api/health (없으면 404 허용, 있으면 본문 ok 여야 정상)
#   NOTARY_INFO   공증 서버 /info 주소 (ok:true, 공개키 일치)
#   NOTARY_PUB    기대 공개키 hex
#   CERT_HOSTS    인증서 만료 확인할 호스트, 공백 구분
#   NTFY_TOPIC    알림 받을 ntfy 주제 이름
set -u
fail=()
code=$(curl -s -o /dev/null -w '%{http_code}' -m 20 "$SITE_URL")
[ "$code" = 200 ] || fail+=("사이트 응답 $code")
if [ -n "${HEALTH_URL:-}" ]; then
  body=$(curl -s -m 20 -w '\n%{http_code}' "$HEALTH_URL"); hc=${body##*$'\n'}; hb=${body%$'\n'*}
  case "$hc" in 404) ;; 200) ;; *) fail+=("상태 점검 $hc ($(echo "$hb"|head -c 40))");; esac
fi
# 공증 서버는 안 쓸 때 꺼지므로, 깨우는 점검은 매시 45~54분(UTC 분 = 한국 시간 분) 실행 한 번만.
# NOTARY_TEST=1 이면 일부러 없는 주소를 불러 "응답 없음" 알림이 오는지 시험한다.
min=$(date -u +%M); min=$((10#$min))
if [ "${NOTARY_TEST:-}" = 1 ] || { [ "$min" -ge 45 ] && [ "$min" -le 54 ]; }; then
  url="$NOTARY_INFO"; [ "${NOTARY_TEST:-}" = 1 ] && url="${NOTARY_INFO%/}-alert-test"
  info=$(curl -s -m 20 "$url")
  if ! echo "$info" | grep -q '"ok":true'; then fail+=("공증 서버 응답 없음/이상");
  elif ! echo "$info" | grep -q "\"notary_pub_hex\":\"$NOTARY_PUB\""; then fail+=("공증 서버 서명 키가 바뀜!");
  fi
fi
for h in ${CERT_HOSTS:-}; do
  end=$(echo | openssl s_client -servername "$h" -connect "$h:443" 2>/dev/null | openssl x509 -noout -enddate 2>/dev/null | cut -d= -f2)
  if [ -z "$end" ]; then fail+=("$h 인증서 확인 실패"); continue; fi
  days=$(( ( $(date -d "$end" +%s) - $(date +%s) ) / 86400 ))
  [ "$days" -ge 14 ] || fail+=("$h 인증서 ${days}일 남음")
done
if [ ${#fail[@]} -gt 0 ]; then
  msg=$(printf '%s\n' "${fail[@]}")
  echo "$msg"
  curl -s -H "Title: OpenGain 장애 감지" -H "Priority: urgent" -H "Tags: rotating_light" -d "$msg" "https://ntfy.sh/$NTFY_TOPIC" >/dev/null
  exit 1
fi
echo "정상"
if [ "${HEARTBEAT:-}" = 1 ]; then
  curl -s -H "Title: OpenGain 감시 정상 작동" -H "Priority: low" -d "사이트·공증 서버·인증서 모두 정상" "https://ntfy.sh/$NTFY_TOPIC" >/dev/null
fi

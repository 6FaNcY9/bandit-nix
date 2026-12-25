# lab-push: one ntfy push. All arguments go to curl (title, priority, body, timeout);
# the exit status is curl's, so the caller decides whether a failed push matters.
# The token comes from $NTFY_TOKEN and goes to curl through a pipe, not as an argument.
# CURL overrides the binary so tests can inject a stub.
"${CURL:-curl}" -fsS -H @<(printf 'Authorization: Bearer %s\n' "${NTFY_TOKEN:-}") "$@" \
  "${NTFY_URL:-http://127.0.0.1:2586}/${NTFY_TOPIC:-mcbots}"

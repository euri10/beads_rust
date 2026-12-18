#!/usr/bin/env bash
# Fixture assertions: blocked_cache_table_missing
set -euo pipefail
target_dir="${1:?usage: assert.sh <target_dir> <stage>}"
stage="${2:?usage: assert.sh <target_dir> <stage>}"
tool_bin="${TOOL_BIN:-br}"
cd "$target_dir"

assert_maintenance() {
    jq -e '
      .current_schema_maintenance_verified == true and
      .recovery_audit.applied_actions == ["current_schema_maintenance"] and
      any(.post_repair.checks[];
          .name == "db.recoverable_anomalies" and .status == "warn" and
          (.message | contains("blocked_issues_cache is marked stale")))
    ' _diag/repair.json >/dev/null || {
      echo "ASSERT FAIL[$stage]: expected maintenance alone with stale cache reported" >&2
      exit 1
    }
}

case "$stage" in
  detect)
    out=$("$tool_bin" doctor --json 2>/dev/null) || true
    echo "$out" | jq -e '
      .checks[] | select(.name == "schema.tables")
      | select(.status == "error")
      | select(.details.missing // [] | tostring | test("blocked_issues_cache"))
    ' >/dev/null || {
      echo "ASSERT FAIL[$stage]: schema.tables did not flag blocked_issues_cache missing" >&2
      echo "$out" | jq '.checks[] | select(.name == "schema.tables")' >&2
      exit 1
    }
    ;;
  prepare_replay)
    # Maintenance stops before cache population. Authorize only the expected
    # follow-up here, leaving the driver's action-log replay check intact.
    assert_maintenance
    "$tool_bin" doctor --repair --json > _diag/rebuild.json
    jq -e '
      .verified == true and
      .recovery_audit.applied_actions == ["blocked_cache_rebuilt"] and
      any(.post_repair.checks[]; .name == "db.recoverable_anomalies" and .status == "ok")
    ' _diag/rebuild.json >/dev/null || {
      echo "ASSERT FAIL[$stage]: expected only a verified blocked cache rebuild" >&2
      exit 1
    }
    ;;
  post_repair)
    assert_maintenance
    if [ -f _diag/repair_replay.json ]; then
      jq -e '
        .verified == true and .repaired == false and
        .recovery_audit.outcome == "nothing_to_repair"
      ' _diag/repair_replay.json >/dev/null || {
        echo "ASSERT FAIL[$stage]: expected a verified no-op after rebuild" >&2
        exit 1
      }
    fi
    out=$("$tool_bin" doctor --json 2>/dev/null) || true
    status=$(echo "$out" | jq -r '.checks[] | select(.name == "schema.tables") | .status')
    if [ "$status" = "error" ]; then
      echo "ASSERT FAIL[$stage]: schema.tables still error post-repair" >&2
      echo "$out" | jq '.checks[] | select(.name == "schema.tables")' >&2
      exit 1
    fi
    # Table must be back.
    bc=$(printf '%s\n' "SELECT COUNT(*) FROM sqlite_master WHERE type='table' AND name='blocked_issues_cache';" \
            | sqlite3 .beads/beads.db 2>/dev/null || echo 0)
    if [ "$bc" != "1" ]; then
      echo "ASSERT FAIL[$stage]: blocked_issues_cache not recreated (count=$bc)" >&2
      exit 1
    fi
    ;;
  post_undo)
    jq -e --arg run "$(cat _diag/runs_after_first_repair)" '.run_id == $run' \
      _diag/undo.json >/dev/null || {
      echo "ASSERT FAIL[$stage]: undo did not target the maintenance run" >&2
      exit 1
    }
    [ -f .beads/beads.db ] || {
      echo "ASSERT FAIL[$stage]: beads.db gone after undo" >&2
      exit 1
    }
    ;;
  *)
    echo "unknown stage: $stage" >&2
    exit 2
    ;;
esac

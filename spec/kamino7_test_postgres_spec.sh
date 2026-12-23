#!/usr/bin/env bash
# shellcheck disable=SC2329

Describe 'home-manager/services/kamino7-test-postgres'
setup_tmp() {
  TMP_DIR="$(mktemp -d)"
  MOCK_BIN="$TMP_DIR/bin"
  mkdir -p "$MOCK_BIN"
  DOCKER_LOG="$TMP_DIR/docker.log"
  : >"$DOCKER_LOG"
}

cleanup_tmp() {
  rm -rf "$TMP_DIR"
}

BeforeEach 'setup_tmp'
AfterEach 'cleanup_tmp'

It 'fails closed when tailscale ip -4 is empty or 0.0.0.0'
cat <<'MOCK' >"$MOCK_BIN/tailscale"
#!/usr/bin/env bash
echo "0.0.0.0"
MOCK
chmod +x "$MOCK_BIN/tailscale"

When run env PATH="$MOCK_BIN:$PATH" \
  KAMINO7_TEST_POSTGRES_PASSWORD="dummy-password" \
  bash "$PWD/home-manager/services/kamino7-test-postgres/start.sh"
The status should be failure
The stderr should include "refusing to start without a valid non-wildcard Tailscale IPv4 address"
End

It 'fails closed when no password is available'
cat <<'MOCK' >"$MOCK_BIN/tailscale"
#!/usr/bin/env bash
echo "100.64.0.7"
MOCK
cat <<'MOCK' >"$MOCK_BIN/docker"
#!/usr/bin/env bash
exit 0
MOCK
chmod +x "$MOCK_BIN/tailscale" "$MOCK_BIN/docker"

When run env PATH="$MOCK_BIN:/usr/bin:/bin" \
  KAMINO7_TEST_POSTGRES_PASSWORD="" \
  TEST_POSTGRES_PASSWORD="" \
  KAMINO7_TEST_POSTGRES_ENV_FILE="$TMP_DIR/missing.env" \
  bash "$PWD/home-manager/services/kamino7-test-postgres/start.sh"
The status should be failure
The stderr should include "missing KAMINO7_TEST_POSTGRES_PASSWORD"
End

It 'no-ops cleanly when container is already running'
cat <<'MOCK' >"$MOCK_BIN/tailscale"
#!/usr/bin/env bash
echo "100.64.0.7"
MOCK
cat <<MOCK >"$MOCK_BIN/docker"
#!/usr/bin/env bash
echo "\$*" >>"$DOCKER_LOG"
case "\$1" in
  ps) echo "kamino7-test-postgres" ;;
  port) echo "100.64.0.7:5433" ;;
esac
MOCK
chmod +x "$MOCK_BIN/tailscale" "$MOCK_BIN/docker"

When run env PATH="$MOCK_BIN:$PATH" \
  bash "$PWD/home-manager/services/kamino7-test-postgres/start.sh"
The status should be success
The contents of file "$DOCKER_LOG" should not include "run -d"
End

It 'launches tmpfs-backed postgres bound strictly to tailscale ip with env-file password'
cat <<'MOCK' >"$MOCK_BIN/tailscale"
#!/usr/bin/env bash
echo "100.64.0.7"
MOCK
cat <<MOCK >"$MOCK_BIN/docker"
#!/usr/bin/env bash
echo "\$*" >>"$DOCKER_LOG"
if [ "\$1" = "ps" ]; then
  exit 0
fi
MOCK
chmod +x "$MOCK_BIN/tailscale" "$MOCK_BIN/docker"
printf 'TEST_POSTGRES_PASSWORD=file-secret-value\n' >"$TMP_DIR/pg.env"

When run env PATH="$MOCK_BIN:$PATH" \
  KAMINO7_TEST_POSTGRES_PASSWORD="" \
  TEST_POSTGRES_PASSWORD="" \
  KAMINO7_TEST_POSTGRES_ENV_FILE="$TMP_DIR/pg.env" \
  bash "$PWD/home-manager/services/kamino7-test-postgres/start.sh"
The status should be success
The contents of file "$DOCKER_LOG" should include "run -d --name kamino7-test-postgres --restart unless-stopped -p 100.64.0.7:5433:5432 --shm-size=8g --mount type=tmpfs,destination=/var/lib/postgresql/data,tmpfs-size=16g"
The contents of file "$DOCKER_LOG" should include "shared_buffers=8GB"
The contents of file "$DOCKER_LOG" should include "max_connections=400"
The contents of file "$DOCKER_LOG" should include "fsync=off"
The contents of file "$DOCKER_LOG" should include "synchronous_commit=off"
The contents of file "$DOCKER_LOG" should include "full_page_writes=off"
End

It 'reaps only valid orphaned etest_* databases'
cat <<MOCK >"$MOCK_BIN/docker"
#!/usr/bin/env bash
echo "\$*" >>"$DOCKER_LOG"
if [ "\$1" = "ps" ]; then
  echo "kamino7-test-postgres"
  exit 0
fi
if [ "\$1" = "exec" ] && printf '%s' "\$*" | grep -q "FROM pg_database"; then
  printf 'etest_old_1\npostgres\netest_bad;drop\netest_old_2\n'
  exit 0
fi
MOCK
chmod +x "$MOCK_BIN/docker"

When run env PATH="$MOCK_BIN:$PATH" \
  bash "$PWD/home-manager/services/kamino7-test-postgres/reap.sh"
The status should be success
The contents of file "$DOCKER_LOG" should include 'DROP DATABASE IF EXISTS "etest_old_1" WITH (FORCE);'
The contents of file "$DOCKER_LOG" should include 'DROP DATABASE IF EXISTS "etest_old_2" WITH (FORCE);'
The contents of file "$DOCKER_LOG" should not include 'DROP DATABASE IF EXISTS "postgres"'
The contents of file "$DOCKER_LOG" should not include 'etest_bad;drop'
End
End

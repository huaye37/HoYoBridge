#!/bin/bash
# Reproducible local engineering gate. Missing SwiftPM dependencies may need a first fetch;
# game downloads, live engine probes, SMB writes and uninstall fixtures are never opted into.
set -euo pipefail
cd "$(dirname "$0")/.."
unset PROTOC_PATH MGB_PROJECT_ROOT MGB_GENSHIN_CN_HOME
unset HOYOBRIDGE_TEST_UNINSTALL_BH3_PATH MGB_TEST_GLOBAL_ENGINE MGB_TEST_GLOBAL_CLEANUP
unset MGB_TEST_LIVE_RUNTIME MGB_TEST_FULL_RUNTIME MGB_TEST_RUNTIME_INSTALL MGB_TEST_ARTWORK_LIVE
unset MGB_TEST_STORAGE_VOLUME MGB_TEST_MIGRATION_SMB_ROOT
unset MGB_TEST_PETIT_PLANET_METADATA MGB_TEST_PLANET_INSTALLED_DIR MGB_TEST_SECOND_PLANET_RESOURCES
unset MGB_TEST_MIGRATION_OUTPUT MGB_TEST_SETTINGS_OUTPUT MGB_TEST_LAYOUT_OUTPUT MGB_TEST_LAYOUT_GAME

swift build
swift run --skip-build bridge-catalog validate Catalogs/development-catalog.json
swift test

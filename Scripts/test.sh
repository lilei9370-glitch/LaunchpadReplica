#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
scratch=$(mktemp -d "${TMPDIR:-/tmp}/launchpad-portable-tests.XXXXXX")
trap 'rm -rf -- "$scratch"' EXIT
mkdir -p "$scratch/home/Library/Preferences" "$scratch/home/Library/Application Support" "$scratch/tmp"
export HOME="$scratch/home" CFFIXED_USER_HOME="$scratch/home" TMPDIR="$scratch/tmp"
run_test() {
  local name=$1; shift
  xcrun --sdk macosx swiftc -O -warnings-as-errors "Tests/$name.swift" "$@" -o "$scratch/$name"
  "$scratch/$name"
}
run_test IntegrationTests Sources/Catalog.swift Sources/LPLayout.swift Sources/SearchIndex.swift
run_test LayoutTests Sources/LPLayout.swift
run_test LegacyTests Sources/LPLayout.swift Sources/LPLegacyImport.swift -lsqlite3
run_test ReleaseUITests Sources/Catalog.swift Sources/ConfigurableShortcut.swift Sources/TrashSafety.swift
run_test VisitTests Sources/VisitPolicy.swift
run_test EditThumbTests Sources/SearchEditor.swift Sources/IconThumbnail.swift
run_test CompactTileTests Sources/CompactTile.swift
run_test DirectoryWatcherTests Sources/DirectoryWatcher.swift
run_test FolderSourceTests Sources/LauncherFolderSources.swift Sources/Catalog.swift Sources/LPLayout.swift Sources/TrashSafety.swift
for name in FolderDragAcceptance NavigationAcceptance FolderCardAcceptance GapAcceptance; do
  python3 - "$scratch/main.swift" "$name" <<'PY'
from pathlib import Path
import sys
core=Path('Sources/main.swift').read_text().split('let app = NSApplication.shared')[0]
if sys.argv[2]=='GapAcceptance':
    pref='UserDefaults.standard.set(Double(gapScale), forKey: "gapScale")'
    assert core.count(pref)==1
    core=core.replace(pref,'gapTestPreferenceWrites += 1')
legacy=Path('Tests/FolderDragAcceptance.fixture').read_text().split('let startTime = CACurrentMediaTime()')[0]
nav=Path('Tests/NavigationAcceptance.fixture').read_text()
nav=nav[nav.index('extension Launcher {'):nav.index('let a=Launcher.dragFixture')]
sections=''
if sys.argv[2]!='FolderDragAcceptance': sections+=legacy
if sys.argv[2]=='FolderCardAcceptance': sections+=nav
Path(sys.argv[1]).write_text(core+sections+Path('Tests/'+sys.argv[2]+'.fixture').read_text())
PY
  sources=()
  for f in Sources/*.swift; do if [[ "$f" != Sources/main.swift ]]; then sources+=("$f"); fi; done
  xcrun --sdk macosx swiftc -O -warnings-as-errors "$scratch/main.swift" "${sources[@]}" -lsqlite3 -o "$scratch/interaction-test"
  "$scratch/interaction-test"
done

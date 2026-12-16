Patches for Qt WebEngine's Chromium submodule (`src/3rdparty`), applied by `.github/workflows/build.yaml` with `git -C src/3rdparty apply` after the patches in `../qtwebengine`. The build skips the step when there are none.

Empty since Qt WebEngine 6.140.1: its Chromium already has Qt's fixup 26d52e30c4 (QTBUG-152328, the Windows ANGLE crash), which the v6.12.0-1 build of 6.140.0 had here.

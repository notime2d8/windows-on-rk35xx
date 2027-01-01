# Put the Windows file here

Exactly one Windows 11 **26H2** (build 26300) **ARM64** `.iso`, `.esd` or
`.wim`, any language:

- the Arm64 ISO from
  [Microsoft](https://www.microsoft.com/software-download/windows11arm64), or
- the `.esd` of **26300.9457** from the
  [Windows on Arm Downloader](https://arkt-7.github.io/woawin/), the tested
  file. Check its SHA-256 against the one the page shows.

Keyboard and region follow the file's language; an English (US) file gives a US
keyboard.

`build.sh` stops on another build unless you add `--any-build`.

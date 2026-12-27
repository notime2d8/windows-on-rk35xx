@echo off
rem SPDX-License-Identifier: BSD-2-Clause-Patent
rem Copyright (c) 2026, Notime2d8
rem USB 1.1 (OHCI) driver for the USB 2.0 ports, so a keyboard there works at the prompt.
rem Only loaded when a prompt is needed; the deployment needs no keyboard.
for %%p in (rkohci) do (
    if exist "X:\Nova\%%p\%%p.inf" drvload "X:\Nova\%%p\%%p.inf"
)
exit /b 0

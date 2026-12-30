---
title: Shmuelie.MicrosoftStore
description: Windows PowerShell wrappers for the public Microsoft Store CLI (store.exe) discovery and category commands.
---

# Shmuelie.MicrosoftStore

Windows PowerShell 7.4+ wrappers for the public Microsoft Store CLI
(`store.exe`).

**Version:** 0.1.0 ·
[README](https://github.com/shmuelie/powershell-modules/blob/main/modules/Shmuelie.MicrosoftStore/README.md) ·
[CHANGELOG](https://github.com/shmuelie/powershell-modules/blob/main/modules/Shmuelie.MicrosoftStore/CHANGELOG.md)

## Install

```powershell
Install-PSResource Shmuelie.MicrosoftStore
Import-Module Shmuelie.MicrosoftStore
```

## Overview

Wraps the public retail `store.exe` discovery and category commands using
`--format jsonl` to return strongly typed `Shmuelie.MicrosoftStore.Product`,
`Shmuelie.MicrosoftStore.ProductDetail`, and `Shmuelie.MicrosoftStore.Category`
objects for pipeline composition.

Importing `Shmuelie.MicrosoftStore` performs no `store.exe` execution or network
calls. Commands fail closed on non-Windows hosts or Windows devices where
`store.exe` is unavailable.

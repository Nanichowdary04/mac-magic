# Mac Magic for Windows 11

Two small tools that make Windows 11 feel like a Mac:

- **App Grid**: a Mac-style dock over the taskbar, floating corners (weather, clock, battery), and a full-screen grid of all your apps. Open it with the Start button, the Windows key or a four-finger pinch. Right-click an app for Run as administrator, Pin to taskbar, Uninstall and more.
- **Window Magic**: windows pour out of the dock when they open and back into it when minimised (the "genie" effect), shrink away when closed, and get round Mac-style buttons.

## Install

**Easiest:** [download Install.cmd](https://github.com/Nanichowdary04/mac-magic/releases/latest/download/Install.cmd) and double-click it. If Windows shows a blue "protected your PC" box, click **More info**, then **Run anyway**.

**Or one line:** open PowerShell, paste this and press Enter:

```powershell
irm https://raw.githubusercontent.com/Nanichowdary04/mac-magic/main/install.ps1 | iex
```

It takes about a minute, needs no administrator rights, and starts by itself every time you sign in. Run it again to update.

## Remove

Double-click `Uninstall.cmd` in the `MacMagic` folder inside your user folder. Your old Windows settings come back.

## What it needs

- Windows 11, with Windows display language in **English** (the dock reads the taskbar's own English labels)
- Works on the main screen only
- "Automatically hide the taskbar" switched off
- Does not work where Windows blocks scripts: Smart App Control switched on, S mode, or some company laptops

## What it changes

- Puts its files in `%USERPROFILE%\MacMagic`
- Adds two sign-in tasks, "App Grid" and "Window Magic"
- Turns on dark mode, transparency and animation effects, centres the taskbar, and hides its search box and Task View button

Nothing is sent anywhere. Everything is readable source, built on your own PC.

## Check that it works

The installer ends with `Done.`, and this lists both tools:

```powershell
Get-Process AppGrid, WindowMagic
```

If one is missing, look at the `.log` and `.errors.txt` files in `%USERPROFILE%\MacMagic`. Run the installer on the PC itself, not in a cloud or Linux environment. If Smart App Control or an antivirus blocks it, leave those on and do not work around them.

To change the tools: each is one `.ps1` with its options at the top. Run it with `-Test` to build and check it, then run `install.ps1` to apply it.

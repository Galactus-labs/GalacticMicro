# GalacticMicro

A tiny **user-mode microkernel** for iPad, by Benjamin (Galactus-labs).

The kernel does only three things, like a real microkernel:

1. schedule tasks
2. pass messages between tasks (IPC)
3. keep the task table

Everything else — console, clock, filesystem, shell — is a separate
task that talks to the others by messages. No task can touch another
task's memory; the message is the only door.

## Commands

`help` · `ps` · `ls` · `cat <file>` · `write <file> <text>` ·
`date` · `echo <text>` · `ipc`

## Build

Unsigned IPA via Codemagic (`codemagic.yaml`, manual start).
Sideload with AltStore/SideStore.

## ROMs (.grom)

Tap **Import ROM** on the home screen and pick a `.grom` file from
Files. It boots right away and gets its own tile. Format: manifest
(`name:`, `identifier:`, `version:`, `init:`), a `---` line, then
`[guest:name]` program sections and `[file:name]` file sections.
Guest commands: `programs`, `run <guest>`, `roms`, `boot <rom>`.

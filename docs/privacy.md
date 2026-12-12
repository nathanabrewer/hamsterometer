---
title: Hamsterometer privacy policy
permalink: /privacy
---

# Privacy Policy for Hamsterometer

**Last updated: December 11, 2026**

## In short

Hamsterometer ("the app") has no account, no server, no analytics, no
advertising and no tracking. It makes no network requests. Nothing it
measures or keeps leaves your Mac. The app's source code is published so that anyone can
read and audit it: <https://github.com/nathanabrewer/hamsterometer>.

## What the app reads

To chart how busy your Mac is, the app reads system-wide counters that macOS
provides to any app:

- CPU time per core, and which cores are which type;
- memory statistics, memory pressure and swap use;
- GPU utilization and GPU memory in use;
- the total bytes read from and written to disks;
- the total bytes sent and received over network interfaces, not their
  contents or destinations;
- the load average and the thermal state.

The Mac App Store version does not read anything about individual apps or
processes.

## What the app keeps on your Mac

All of this is stored in the app's own container on your Mac and nowhere
else:

- **History**: per-minute measurements for 48 hours and 15-minute summaries
  for 30 days. **Settings → Clear History** deletes it.
- **Recorded sessions**: the summaries of the runs you record, until you
  delete them.
- **Your settings**, such as what the menu bar shows.
- **A summary for the widget**: the latest measurements and the last hour,
  so the desktop widget can draw them.

**Save Image…** writes a picture of the dashboard only to the place you
choose.

Deleting the app removes it. macOS may keep the app's shared folder, which
holds the history and sessions, at
`~/Library/Group Containers/2T95U247C9.com.nathanabrewer.hamsterometer`; you
can delete that folder too.

## Children

The app collects no information from anyone, including children.

## Changes

Changes to this policy are published on this page, with a new date at the
top.

## Contact

Questions about privacy go to the project's issue tracker:
<https://github.com/nathanabrewer/hamsterometer/issues>.

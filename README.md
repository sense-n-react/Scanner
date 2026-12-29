# Scanner for macOS

A macOS app that shows disk usage as a sunburst chart.
It is modeled on the features of [Scanner](http://www.steffengerlach.de/freeware/), the Windows freeware by Steffen Gerlach, and written from scratch in Swift / AppKit. It contains no code or images from the original.

<img src="docs/screenshot.png" width="720" alt="Scanner showing /System/Library as a sunburst chart">

## Building

Xcode is not required; the Command Line Tools are enough.

    scripts/build-app.sh   # creates build/Scanner.app
    scripts/test.sh        # runs the tests

## Installing

Quit Scanner if it is running, then copy the app to your Applications folder:

    ditto build/Scanner.app /Applications/Scanner.app

To update, rebuild and run the same command again.

## Usage

The interface is available in English and Japanese. It follows the system language by default; to change it, choose Scanner > Language (言語). The window and menus switch immediately, and standard macOS panels follow the next time you open the app.

- To scan, click a volume name on the left, choose a folder, or drop a folder on the window.
- In Finder, right-click a folder and choose Scan with Scanner (it may be in the Services submenu). If it is missing, turn it on in System Settings > Keyboard > Keyboard Shortcuts > Services.
- To open another window, press ⌘N. Each window scans on its own. Folders opened from Finder or with `open -a Scanner <folder>` get their own window, unless one is still showing the volume list.
- Hover over a segment to see its path, size, and file count.
- Click a folder to zoom in. Click the Up button (⌘↑) or the center circle to go up one level.
- Going above the folder where the scan started scans the parent folder. If you cancel that scan, the previous view comes back.
- Right-click an item to open it, show it in Finder, copy its path, hide it from the chart, move it to the Trash, or delete it permanently.

Folders are drawn in stronger colors and files in paler ones. When a whole volume is shown, the pink part of the center circle is free space. The gray segment is space that is in use but not visible as files, such as snapshots, other system areas, and unreadable locations.

## Details

- Sizes are the space allocated on disk, not logical file sizes.
- Hard links are counted once. APFS clones cannot be told apart, so they are counted more than once.
- Symbolic links are not followed, and scans do not cross into other volumes.
- Items smaller than 0.12% of the total are not drawn, but they are included in the totals.
- Folders that cannot be read count as almost nothing, so totals may be too small. Click the warning at the bottom of the window to list them.
- Reading every folder requires Full Disk Access (System Settings > Privacy & Security > Full Disk Access). The app is ad-hoc signed, so you may need to grant access again after rebuilding.

## License

[MIT](LICENSE)

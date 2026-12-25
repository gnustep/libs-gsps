# libs-gsps

**ShowPage** is a native PostScript viewer for GNUstep built on the GSPS framework.

GSPS interprets a subset of PostScript in process. On GNUstep, AppKit passes
paths to the current graphics context through `GSSendBezierPath:` and the
built-in DPS stroke, fill and clipping callbacks. Text and images use the
same AppKit drawing context. No external PostScript interpreter is invoked.
The framework and viewer are licensed under the LGPL.

## Building and running

Build with `make` in a configured GNUstep environment with zlib development headers. On Linux, to run the
viewer from the build tree before installing the framework, use

```sh
LD_LIBRARY_PATH="$PWD/GSPS/GSPS.framework/Versions/Current:$LD_LIBRARY_PATH" \
  Applications/ShowPage/ShowPage.app/ShowPage "$PWD/Tests/Example4.ps"
```

Use **File → Previous Page** and **File → Next Page** to navigate. The window
title includes the page number and any native interpreter error.
**File → Close** releases the document and keeps the viewer running. Use
**File → Open** to load another document or **Quit** to exit.

## GNUstep Services

After installing ShowPage and GSPS, run `make_services` as the desktop user
to refresh the services cache. In a compatible app, select trusted PostScript
source or EPS data and open **Services → ShowPage**.

- **Render PostScript** returns the first page as TIFF at one pixel per
  PostScript point. The caller must accept TIFF. The service limits the image
  to 16,384 pixels per side and 16,777,216 pixels total.
- **Preview PostScript** replaces the document in ShowPage's viewer window
  and lets you navigate all pages.

Both accept `NSPostScriptPboardType` or `NSStringPboardType`. To request a TIFF
from another GNUstep app, put the source on a pasteboard named `board` and use

```objc
[NSApp registerServicesMenuSendTypes:@[NSPostScriptPboardType, NSStringPboardType]
                        returnTypes:@[NSTIFFPboardType]];
if (NSPerformService(@"ShowPage/Render PostScript", board))
  {
    NSData *tiff = [board dataForType:NSTIFFPboardType];
    // Use the TIFF data in the calling app.
  }
```

## Native rendering

Create one `PSInterpreter` per document. Call `interpretFileAtPath:` or
`interpretString:`, check `lastError`, and call `render` in an active AppKit
drawing context. Unsupported executable names stop interpretation. Earlier
drawing operations may still be visible in a partial preview.

Each `showpage` saves the page and resets the drawing state. A final drawing
without `showpage` is also available. Use `pageCount`, `selectPageAtIndex:`
(zero-based), and `currentPageRect` to select and size the output. The
`renderOperations` property refers to the selected page.

Native support includes paths, transforms, line styles, clipping, text with
installed fonts, and approximate CMYK to RGB conversion. Image support includes
1, 2, 4 and 8 bit components, interleaved color images, masks, image dictionaries,
string and procedure sources, inline `readhexstring`, and `ASCIIHexDecode`
on `currentfile`. ASCII85 and ASCIIHex image streams can also use Flate
or RGB JPEG compression. Images are limited to 16,777,216 pixels each.

`Tests/document-a4.ps` uses embedded Type 3 fonts with `BuildChar` procedures.
The interpreter registers its CMap resources and renders all four pages,
including both photos and the chart. Full CID font composition, other
embedded font formats and print-specific overprint and transfer effects
remain unsupported.

Procedure nesting is limited to 256. Each call allows one million execution
steps plus two per input character, up to seven million steps total.
These limits do not make the interpreter a sandbox. Use trusted inputs.

## Regression tests

Run `Tests/run.sh` with GNUstep, Clang and a display or Xvfb. The suite
checks native rendering and page navigation. It intentionally exercises
error paths and logs those errors before reporting success.

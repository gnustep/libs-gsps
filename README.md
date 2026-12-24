# libs-gsps

GSPS interprets a subset of PostScript in process. On GNUstep, AppKit passes
paths to the current graphics context through `GSSendBezierPath:` and the
built-in DPS stroke, fill and clipping callbacks. Text and images use the
same AppKit drawing context. No external PostScript interpreter is invoked.
The framework and viewer are licensed under the LGPL.

## Building and running

Build with `make` in a configured GNUstep environment. On Linux, to run the
viewer from the build tree before installing the framework, use

```sh
LD_LIBRARY_PATH="$PWD/GSPS/GSPS.framework/Versions/Current:$LD_LIBRARY_PATH" \
  Applications/gsps/gsps.app/gsps "$PWD/Tests/Example4.ps"
```

Use **File → Previous Page** and **File → Next Page** to navigate. The window
title includes the page number and any native interpreter error.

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
on `currentfile`. Images are limited to 16,777,216 pixels each.
The interpreter limits procedure nesting to 256 and execution to one million
steps per call. These limits do not make it a sandbox. Use trusted inputs.

Embedded font programs, resource handling and compressed streams remain
unsupported. For example, `Tests/document-a4.ps` currently stops at
`findresource`. The viewer reports the error in the window title.

## Regression tests

Run `Tests/run.sh` with GNUstep, Clang and a display or Xvfb. The suite
checks native rendering and page navigation. It intentionally exercises
error paths and logs those errors before reporting success.

#import "PSInterpreter.h"
#import "PSGraphicsState.h"

// Exercise the viewer delegate with the test runner's entry point.
#define main showPageViewerMain
#import "../Applications/ShowPage/ShowPage_main.m"

#undef main

#define CHECK(test) do { if (!(test)) { NSLog(@"Failed line %d: %s", __LINE__, #test); exit(1); } } while (0)

static NSBitmapImageRep *render(PSInterpreter *ps)
{
  NSImage *image = [[NSImage alloc] initWithSize:ps.currentPageRect.size];
  [image lockFocus];
  [ps render];
  [image unlockFocus];
  return [NSBitmapImageRep imageRepWithData:[image TIFFRepresentation]];
}

// Test the centers of solid regions to avoid backend-dependent antialiasing.
static void pixel(NSBitmapImageRep *bitmap, NSInteger x, NSInteger y, unsigned rgb)
{
  NSColor *color = [[bitmap colorAtX:x y:y] colorUsingColorSpaceName:NSCalibratedRGBColorSpace];
  CHECK(color);
  CHECK(fabs(color.redComponent * 255 - (rgb >> 16)) < 4);
  CHECK(fabs(color.greenComponent * 255 - ((rgb >> 8) & 255)) < 4);
  CHECK(fabs(color.blueComponent * 255 - (rgb & 255)) < 4);
}

static PSInterpreter *load(NSString *file)
{
  PSInterpreter *ps = [PSInterpreter new];
  [ps interpretFileAtPath:[@"Tests" stringByAppendingPathComponent:file]];
  CHECK(!ps.lastError && !ps.operandStack.count && ps.renderOperations.count);
  return ps;
}

static void nativeTests(void)
{
  PSInterpreter *ps = [PSInterpreter new];
  [ps interpretString:@"1 2 5 {} for 3 -1 1 {} for 3 -1 roll"];
  CHECK(([ps.operandStack isEqual:@[@1, @3, @5, @2, @1, @3]]));
  [ps interpretString:@"clear 7 8 translate 2 3 scale 4 5 moveto 3 2 rlineto currentpoint"];
  CHECK(([ps.operandStack isEqual:@[@7, @7]]));
  CHECK(NSEqualPoints(ps.graphicsState.currentPoint, NSMakePoint(21, 29)));
  [ps interpretString:@"clear 1 2 3 4 5 6 rcurveto currentpoint"];
  CHECK(([ps.operandStack isEqual:@[@12, @13]]));
  [ps interpretString:@"newpath currentpoint"];
  CHECK([ps.lastError.localizedDescription containsString:@"nocurrentpoint"]);
  [ps interpretString:@"clear 12 missingOperator 5"];
  CHECK([ps.lastError.localizedDescription containsString:@"missingOperator"]);
  CHECK([ps.operandStack isEqual:@[@12]]);
  [ps interpretString:@"clear add"];
  CHECK([ps.lastError.localizedDescription containsString:@"stackunderflow"]);
  [ps interpretString:@"[0 0] 0 setdash"];
  CHECK([ps.lastError.localizedDescription containsString:@"rangecheck"]);

  ps = [PSInterpreter new];
  [ps interpretString:@"<< /PageSize [100 80] >> setpagedevice "
    "1 0 0 setrgbcolor 10 10 translate 2 3 scale 0 0 10 10 rectfill showpage "
    "<< /PageSize [50 50] >> setpagedevice 0 0 20 20 rectfill showpage"];
  CHECK(!ps.lastError && ps.pageCount == 2 && ps.currentPageIndex == 0);
  CHECK(NSEqualSizes(ps.currentPageRect.size, NSMakeSize(100, 80)));
  NSBitmapImageRep *bitmap = render(ps);
  pixel(bitmap, 25, 45, 0xff0000);
  pixel(bitmap, 35, 45, 0xffffff);
  CHECK([ps selectPageAtIndex:1] && ![ps selectPageAtIndex:2]);
  CHECK(NSEqualSizes(ps.currentPageRect.size, NSMakeSize(50, 50)));
  pixel(render(ps), 5, 45, 0);
  CHECK([ps selectPageAtIndex:0]);
  pixel(render(ps), 25, 45, 0xff0000);

  ps = [PSInterpreter new];
  [ps interpretString:@"/w 20 def << /PageSize [w 2 mul w] >> setpagedevice "
    "40 20 scale << /Width 2 /Height 1 /BitsPerComponent 8 "
    "/ImageMatrix [2 0 0 -1 0 1] /Decode [1 0] "
    "/DataSource currentfile /ASCIIHexDecode filter >> image 00ff> showpage"];
  CHECK(!ps.lastError && !ps.operandStack.count);
  bitmap = render(ps);
  pixel(bitmap, 10, 10, 0xffffff);
  pixel(bitmap, 30, 10, 0);

  ps = [PSInterpreter new];
  [ps interpretString:@"<< /PageSize [80 80] >> setpagedevice "
    "0 0 40 80 rectclip "
    "0 0 moveto 80 0 lineto 80 40 lineto 0 40 lineto closepath clip newpath "
    "0 0 80 80 rectfill"];
  CHECK(!ps.lastError);
  bitmap = render(ps);
  pixel(bitmap, 20, 60, 0);
  pixel(bitmap, 60, 60, 0xffffff);
  pixel(bitmap, 20, 20, 0xffffff);

  ps = [PSInterpreter new];
  [ps interpretString:@"2 2 scale /Helvetica 14 selectfont 0 0 moveto "
    "(Test) stringwidth pop <54657374> show currentpoint pop sub"];
  CHECK(!ps.lastError && ps.operandStack.count == 1);
  CHECK(fabs([ps.operandStack[0] doubleValue]) < 0.001);
  [ps interpretString:@"clear 1 setlinecap [3 4] 1 setdash gsave 2 setlinecap "
    "[] 0 setdash grestore currentlinecap currentdash"];
  CHECK(([ps.operandStack isEqual:@[@1, @[@3, @4], @1]]));

  ps = load(@"Example4.ps");
  CHECK(ps.renderOperations.count == 21);
  CHECK([[[ps.renderOperations valueForKey:@"text"] filteredArrayUsingPredicate:
    [NSPredicate predicateWithFormat:@"SELF == '500'"]] count] == 1);
  bitmap = render(ps);
  pixel(bitmap, 150, 642, 0);
  pixel(bitmap, 155, 638, 0xffffff);
  NSColor *grid = [[bitmap colorAtX:100 y:500] colorUsingColorSpaceName:NSCalibratedRGBColorSpace];
  CHECK(grid.blueComponent > grid.redComponent + 0.1);

  bitmap = render(load(@"images.ps"));
  unsigned colors[] = {
    0, 0xffffff, 0xff0000, 0x00ff00,
    0x808080, 0, 0x0000ff, 0xffffff,
    0xff0000, 0xffffff, 0, 0xffffff,
    0xffffff, 0xff0000, 0xffffff, 0
  };
  for (int i = 0; i < 16; i++) pixel(bitmap, 15 + i % 4 * 30, 15 + i / 4 * 30, colors[i]);

  ps = [PSInterpreter new];
  [ps interpretString:@"/Missing /ProcSet resourcestatus /Sample << /Value 42 >> /CMap "
                       "defineresource pop /Sample /CMap findresource /Value get"];
  CHECK(!ps.lastError && ([ps.operandStack isEqual:@[@NO, @42]]));
  [ps interpretString:@"/Missing /ProcSet findresource"];
  CHECK([ps.lastError.localizedDescription containsString:@"undefinedresource"]);

  ShowPageApplicationDelegate *viewer = [ShowPageApplicationDelegate new];
  __weak PSInterpreter *largeDocument;
  @autoreleasepool
    {
      CHECK([viewer application:NSApp openFile:@"Tests/document-a4.ps"]);
      ps = viewer.interpreter;
      largeDocument = ps;
      CHECK(!ps.lastError && !ps.operandStack.count);
      CHECK(ps.pageCount == 4);
      for (NSUInteger i = 0; i < 4; i++)
        {
          if (i) [viewer nextPage:nil];
          CHECK(ps.currentPageIndex == i);
          [viewer.window display];
          CHECK(NSEqualSizes(ps.currentPageRect.size, NSMakeSize(595, 842)));
          CHECK(ps.renderOperations.count > 1000);
          bitmap = render(ps);
          // Each page has a paragraph at the top, painted by embedded Type 3 glyphs.
          NSUInteger ink = 0;
          for (NSInteger y = 35; y < 70; y++)
            for (NSInteger x = 220; x < 330; x++)
              if ([[[bitmap colorAtX:x y:y] colorUsingColorSpaceName:NSCalibratedRGBColorSpace]
                    redComponent] < 0.6) ink++;
          CHECK(ink > 100);
          if (i == 0 || i == 1)
            {
              CHECK([[ps.renderOperations valueForKey:@"type"] containsObject:@"image"]);
              NSColor *photo = [[bitmap colorAtX:i ? 100 : 410 y:i ? 100 : 135]
                                 colorUsingColorSpaceName:NSCalibratedRGBColorSpace];
              CHECK(photo && photo.greenComponent < 0.9);
              if (!i) CHECK(photo.redComponent > photo.greenComponent + 0.2);
            }
          if (i == 2) pixel(bitmap, 220, 735, 0xff0000);
        }

      [viewer previousPage:nil];
      CHECK(ps.currentPageIndex == 2);
      CHECK(!viewer.window.isReleasedWhenClosed);
      CHECK(![viewer applicationShouldTerminateAfterLastWindowClosed:NSApp]);
      ps = nil;
      [viewer.window performClose:nil];
      CHECK(!viewer.window.isVisible);
      CHECK(!viewer.interpreter && !viewer.renderView.interpreter && !viewer.documentPath);
    }
  CHECK(!largeDocument);
  CHECK([viewer application:NSApp openFile:@"Tests/testprinter.ps"]);
  CHECK(viewer.window.isVisible && viewer.interpreter && !viewer.interpreter.lastError);
  @autoreleasepool { [viewer.window close]; }
  viewer = nil;

  for (NSString *name in @[@"testpage.ps", @"printerarea.ps", @"testprinter.ps"])
    CHECK(render(load(name)));
}

static void serviceTests(void)
{
  ShowPageApplicationDelegate *viewer = [ShowPageApplicationDelegate new];
  NSPasteboard *board = [NSPasteboard pasteboardWithUniqueName];
  NSString *error = nil;
  NSString *source = @"<< /PageSize [40 20] >> setpagedevice "
    "1 0 0 setrgbcolor 0 0 40 20 rectfill showpage showpage";
  [board declareTypes:@[NSPostScriptPboardType] owner:nil];
  [board setData:[source dataUsingEncoding:NSUTF8StringEncoding] forType:NSPostScriptPboardType];
  [viewer previewPostScript:board userData:nil error:&error];
  CHECK(!error && viewer.interpreter.pageCount == 2);
  [viewer nextPage:nil];
  PSInterpreter *preview = viewer.interpreter;

  [board declareTypes:@[NSStringPboardType] owner:nil];
  [board setString:source forType:NSStringPboardType];
  [viewer renderPostScript:board userData:nil error:&error];
  CHECK(!error && viewer.interpreter == preview && preview.currentPageIndex == 1);
  NSBitmapImageRep *bitmap = [NSBitmapImageRep imageRepWithData:[board dataForType:NSTIFFPboardType]];
  CHECK(bitmap.pixelsWide == 40 && bitmap.pixelsHigh == 20);
  pixel(bitmap, 10, 10, 0xff0000);

  [board declareTypes:@[NSStringPboardType] owner:nil];
  [board setString:@"missingOperator" forType:NSStringPboardType];
  [viewer renderPostScript:board userData:nil error:&error];
  CHECK([error containsString:@"missingOperator"]);
  CHECK([[board stringForType:NSStringPboardType] isEqualToString:@"missingOperator"]);
  error = nil;
  [board setString:@"<< /PageSize [50000 50000] >> setpagedevice showpage" forType:NSStringPboardType];
  [viewer renderPostScript:board userData:nil error:&error];
  CHECK(error && ![board.types containsObject:NSTIFFPboardType]);
  [board releaseGlobally];
  [viewer.window orderOut:nil];
}

static void viewerTests(void)
{
  ShowPageApplicationDelegate *viewer = [[ShowPageApplicationDelegate alloc] init];
  NSWindow *window;
  CGFloat top;

  CHECK([viewer application: NSApp openFile: @"Tests/testprinter.ps"]);
  window = [viewer window];
  top = NSMaxY([window frame]);
  CHECK([viewer application: NSApp openFile: @"Tests/images.ps"]);
  CHECK(NSMaxY([window frame]) == top);
  CHECK(NSEqualSizes([[viewer renderView] bounds].size, NSMakeSize(120, 120)));
  CHECK([viewer application: NSApp openFile: @"Tests/testprinter.ps"]);
  CHECK(NSMaxY([window frame]) == top);
  [window orderOut: nil];
}

int main(void)
{
  @autoreleasepool
    {
      [NSApplication sharedApplication];
      @try
        {
          nativeTests();
          viewerTests();
          serviceTests();
        }
      @catch (NSException *exception)
        {
          NSLog(@"%@", exception);
          return 1;
        }
      NSLog(@"Rendering tests passed");
    }
  return 0;
}

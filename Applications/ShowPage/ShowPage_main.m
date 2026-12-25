/*                                                                                                                                                                                                                                     
  Copyright (C) 2013 Free Software Foundation, Inc.                                                                                                                                                                                   

  Author:  Gregory Casamento <greg.casamento@gmail.com>                                                                                                                                                                    
  Date: 2025
  This file is part of the GNUstep GUI Library.

  This library is free software; you can redistribute it and/or                                                                                                                                                                       
  modify it under the terms of the GNU Lesser General Public                                                                                                                                                                          
  License as published by the Free Software Foundation; either                                                                                                                                                                        
  version 2 of the License, or (at your option) any later version.

  This library is distributed in the hope that it will be useful,
  but WITHOUT ANY WARRANTY; without even the implied warranty of                                                                                                                                                                   
  MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the GNU
  Lesser General Public License for more details.
                                                                                                                                                                                                                                          
  You should have received a copy of the GNU Lesser General Public
  License along with this library; see the file COPYING.LIB. 
  If not, see <http://www.gnu.org/licenses/> or write to the
  Free Software Foundation, 51 Franklin Street, Fifth Floor,
  Boston, MA 02110-1301, USA.
*/

#import <GSPS/PSGraphicsState.h>
#import <GSPS/PSInterpreter.h>
#import <GSPS/PSRenderView.h>

@interface ShowPageApplicationDelegate : NSObject <NSApplicationDelegate, NSWindowDelegate>
@property (nonatomic, strong) NSWindow *window;
@property (nonatomic, strong) PSRenderView *renderView;
@property (nonatomic, strong) PSInterpreter *interpreter;
@property (nonatomic, copy) NSString *documentPath;
@end

@implementation ShowPageApplicationDelegate

- (void)applicationDidFinishLaunching:(NSNotification *)notification
{
  (void)notification;

  [NSApp setServicesProvider:self];
  [self installMainMenu];
  [self createWindowIfNeeded];

  NSArray *arguments = [[NSProcessInfo processInfo] arguments];
  // GNUstep may already have sent application:openFile: during startup.
  if (!_documentPath && arguments.count > 1 && ![arguments[1] hasPrefix:@"-"])
    {
      [self loadDocumentAtPath:arguments[1]];
    }

  [NSApp activateIgnoringOtherApps:YES];
}

- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)sender
{
  (void)sender;
  return NO;
}

- (void)windowWillClose:(NSNotification *)notification
{
  if (notification.object != _window) return;

  // Drop the page cache while AppKit is still running. The next Open
  // reuses the window and view with a fresh interpreter.
  _interpreter.renderView = nil;
  _renderView.interpreter = nil;
  self.interpreter = nil;
  self.documentPath = nil;
}

- (BOOL)application:(NSApplication *)sender openFile:(NSString *)filename
{
  (void)sender;
  [self createWindowIfNeeded];
  [self loadDocumentAtPath:filename];
  return YES;
}

- (void)openDocument:(id)sender
{
  (void)sender;

  NSOpenPanel *panel = [NSOpenPanel openPanel];
  [panel setCanChooseFiles:YES];
  [panel setCanChooseDirectories:NO];
  [panel setAllowsMultipleSelection:NO];
#if defined(__clang__)
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
#endif
  [panel setAllowedFileTypes:@[@"ps", @"eps"]];
#if defined(__clang__)
#pragma clang diagnostic pop
#endif

  if ([panel runModal] == NSModalResponseOK)
    {
      [self createWindowIfNeeded];
      [self loadDocumentAtPath:[[panel URL] path]];
    }
}

- (void)installMainMenu
{
  NSString *appName = [[NSBundle mainBundle] objectForInfoDictionaryKey:@"CFBundleDisplayName"];
  if ([appName length] == 0)
    {
      appName = [[NSBundle mainBundle] objectForInfoDictionaryKey:@"CFBundleName"];
    }
  if ([appName length] == 0)
    {
      appName = [[NSProcessInfo processInfo] processName];
    }

  NSMenu *mainMenu = [[NSMenu alloc] initWithTitle:appName];

  NSMenuItem *appMenuItem = [[NSMenuItem alloc] initWithTitle:appName
                                                       action:nil
                                                keyEquivalent:@""];
  [mainMenu addItem:appMenuItem];

  NSMenu *appMenu = [[NSMenu alloc] initWithTitle:appName];
  [appMenu addItemWithTitle:[NSString stringWithFormat:@"About %@", appName]
                     action:@selector(orderFrontStandardAboutPanel:)
              keyEquivalent:@""];
  [appMenu addItem:[NSMenuItem separatorItem]];

  NSMenuItem *servicesMenuItem = [[NSMenuItem alloc] initWithTitle:@"Services"
                                                            action:nil
                                                     keyEquivalent:@""];
  NSMenu *servicesMenu = [[NSMenu alloc] initWithTitle:@"Services"];
  [servicesMenuItem setSubmenu:servicesMenu];
  [appMenu addItem:servicesMenuItem];
  [NSApp setServicesMenu:servicesMenu];
  [appMenu addItem:[NSMenuItem separatorItem]];

  [appMenu addItemWithTitle:[NSString stringWithFormat:@"Hide %@", appName]
                     action:@selector(hide:)
              keyEquivalent:@"h"];
  [appMenu addItemWithTitle:@"Hide Others"
                     action:@selector(hideOtherApplications:)
              keyEquivalent:@"H"];
  [appMenu addItemWithTitle:@"Show All"
                     action:@selector(unhideAllApplications:)
              keyEquivalent:@""];
  [appMenu addItem:[NSMenuItem separatorItem]];

  [appMenu addItemWithTitle:[NSString stringWithFormat:@"Quit %@", appName]
                     action:@selector(terminate:)
              keyEquivalent:@"q"];
  [appMenuItem setSubmenu:appMenu];

  NSMenuItem *fileMenuItem = [[NSMenuItem alloc] initWithTitle:@"File"
                                                        action:nil
                                                 keyEquivalent:@""];
  [mainMenu addItem:fileMenuItem];

  NSMenu *fileMenu = [[NSMenu alloc] initWithTitle:@"File"];
  NSMenuItem *openItem = [[NSMenuItem alloc] initWithTitle:@"Open..."
                                                    action:@selector(openDocument:)
                                             keyEquivalent:@"o"];
  [openItem setTarget:self];
  [fileMenu addItem:[NSMenuItem separatorItem]];
  [[fileMenu addItemWithTitle:@"Previous Page" action:@selector(previousPage:)
                keyEquivalent:@"["] setTarget:self];
  [[fileMenu addItemWithTitle:@"Next Page" action:@selector(nextPage:)
                keyEquivalent:@"]"] setTarget:self];
  [fileMenu addItem:openItem];
  [fileMenu addItem:[NSMenuItem separatorItem]];
  [fileMenu addItemWithTitle:@"Close"
                      action:@selector(performClose:)
               keyEquivalent:@"w"];
  [fileMenuItem setSubmenu:fileMenu];

  NSMenuItem *windowMenuItem = [[NSMenuItem alloc] initWithTitle:@"Window"
                                                          action:nil
                                                   keyEquivalent:@""];
  [mainMenu addItem:windowMenuItem];

  NSMenu *windowMenu = [[NSMenu alloc] initWithTitle:@"Window"];
  [windowMenu addItemWithTitle:@"Minimize"
                        action:@selector(performMiniaturize:)
                 keyEquivalent:@"m"];
  [windowMenu addItemWithTitle:@"Bring All to Front"
                        action:@selector(arrangeInFront:)
                 keyEquivalent:@""];
  [windowMenuItem setSubmenu:windowMenu];
  [NSApp setWindowsMenu:windowMenu];

  [NSApp setMainMenu:mainMenu];
}

- (void)createWindowIfNeeded
{
  if (_window != nil)
    {
      [_window makeKeyAndOrderFront:nil];
      return;
    }

  NSRect frame = NSMakeRect(0, 0, 640, 640);
  _window = [[NSWindow alloc] initWithContentRect:frame
                                        styleMask:(NSWindowStyleMaskTitled |
                                                   NSWindowStyleMaskClosable |
                                                   NSWindowStyleMaskResizable |
                                                   NSWindowStyleMaskMiniaturizable)
                                          backing:NSBackingStoreBuffered
                                            defer:NO];
  // The delegate owns and reuses this window. ARC releases it at teardown.
  [_window setReleasedWhenClosed:NO];
  [_window setDelegate:self];
  [_window setTitle:@"ShowPage"];
  [_window center];

  _renderView = [[PSRenderView alloc] initWithFrame:frame];
  [_renderView setAutoresizingMask:(NSViewWidthSizable | NSViewHeightSizable)];
  [_window setContentView:_renderView];
  [_window makeKeyAndOrderFront:nil];
}

- (void)displayPage
{
  // Keep the top left fixed when switching between different page sizes.
  NSRect frame = [_window frame];
  NSRect content = [_window contentRectForFrameRect: frame];
  CGFloat top = NSMaxY(frame);

  content.size = _interpreter.currentPageRect.size;
  frame = [_window frameRectForContentRect: content];
  frame.origin.y = top - NSHeight(frame);
  [_window setFrame: frame display: YES];

  NSString *title = [_documentPath lastPathComponent];
  if (_interpreter.pageCount > 1)
    title = [title stringByAppendingFormat:@" (%lu/%lu)",
      (unsigned long)_interpreter.currentPageIndex + 1, (unsigned long)_interpreter.pageCount];
  if (_interpreter.lastError)
    title = [title stringByAppendingFormat:@" — %@", _interpreter.lastError.localizedDescription];
  [_window setTitle:title];
  [_renderView setNeedsDisplay:YES];
}

- (void)previousPage:(id)sender
{
  if (_interpreter.currentPageIndex && [_interpreter selectPageAtIndex:_interpreter.currentPageIndex - 1])
    [self displayPage];
}

- (void)nextPage:(id)sender
{
  if ([_interpreter selectPageAtIndex:_interpreter.currentPageIndex + 1]) [self displayPage];
}

- (void)showInterpreter:(PSInterpreter *)interpreter title:(NSString *)title
{
  self.documentPath = title;
  _interpreter.renderView = nil;
  self.interpreter = interpreter;
  _renderView.interpreter = interpreter;
  interpreter.renderView = _renderView;
  [self displayPage];
}

- (void)loadDocumentAtPath:(NSString *)path
{
  PSInterpreter *interpreter = [PSInterpreter new];
  [interpreter interpretFileAtPath:path];
  [self showInterpreter:interpreter title:path];
}

- (PSInterpreter *)interpretPasteboard:(NSPasteboard *)board error:(NSString **)error
{
  NSString *source = nil;
  NSString *type = [board availableTypeFromArray:@[NSPostScriptPboardType, NSStringPboardType]];
  if ([type isEqualToString:NSPostScriptPboardType])
    {
      NSData *data = [board dataForType:type];
      if (data.length)
        source = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding]
              ?: [[NSString alloc] initWithData:data encoding:NSISOLatin1StringEncoding];
    }
  else if (type)
    source = [board stringForType:type];

  if (!source.length)
    {
      if (error) *error = @"No PostScript data was supplied.";
      return nil;
    }

  PSInterpreter *interpreter = [PSInterpreter new];
  [interpreter interpretString:source];
  if (interpreter.lastError)
    {
      if (error) *error = interpreter.lastError.localizedDescription;
      return nil;
    }
  return interpreter;
}

- (void)previewPostScript:(NSPasteboard *)board userData:(NSString *)userData error:(NSString **)error
{
  (void)userData;
  PSInterpreter *interpreter = [self interpretPasteboard:board error:error];
  if (!interpreter) return;
  [self createWindowIfNeeded];
  [self showInterpreter:interpreter title:@"PostScript Preview"];
  [NSApp activateIgnoringOtherApps:YES];
}

- (void)renderPostScript:(NSPasteboard *)board userData:(NSString *)userData error:(NSString **)error
{
  (void)userData;
  PSInterpreter *interpreter = [self interpretPasteboard:board error:error];
  if (!interpreter) return;

  // Limit offscreen allocation before asking the graphics backend for a surface.
  NSSize size = interpreter.currentPageRect.size;
  size.width = ceil(size.width);
  size.height = ceil(size.height);
  if (!(size.width > 0 && size.height > 0 && size.width <= 16384 &&
        size.height <= 16384 && size.width * size.height <= 16777216))
    {
      if (error) *error = @"Invalid or oversized PostScript page.";
      return;
    }

  NSImage *image = [[NSImage alloc] initWithSize:size];
  [image lockFocus];
  @try
    {
      [interpreter render];
    }
  @finally
    {
      [image unlockFocus];
    }

  NSData *tiff = [image TIFFRepresentation];
  if (!tiff.length)
    {
      if (error) *error = @"Could not encode the page as TIFF.";
      return;
    }
  [board declareTypes:@[NSTIFFPboardType] owner:nil];
  if (![board setData:tiff forType:NSTIFFPboardType] && error)
    *error = @"Could not write the TIFF image to the pasteboard.";
}

@end

int main(int argc, const char * argv[])
{
  (void)argc;
  (void)argv;

    @autoreleasepool
      {
        NSApplication *app = [NSApplication sharedApplication];
        ShowPageApplicationDelegate *delegate = [[ShowPageApplicationDelegate alloc] init];
        [app setDelegate:delegate];
        [app run];
      }
    
    return 0;
}

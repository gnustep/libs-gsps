/*
  Copyright (C) 2013 Free Software Foundation, Inc.

  Author:  Gregory Casamento <greg.casamento@gmail.com>
  Date: 2025
  This file is part of the GNUstep GUI Library.

  This library is free software; you can redistribute it and/or
  modify it under the terms of the GNU Lesser General Public
  License as published by the Free Software Foundation; either
  version 2 of the License, or (at your option) any later version.
*/

#import "PSInterpreter.h"
#import "PSGraphicsState.h"

#include <ctype.h>
#include <math.h>
#include <zlib.h>

#if defined(__APPLE__) && defined(MAC_OS_X_VERSION_MAX_ALLOWED) && MAC_OS_X_VERSION_MAX_ALLOWED >= 110000
#define GSPS_EVEN_ODD_WINDING_RULE NSWindingRuleEvenOdd
#else
#define GSPS_EVEN_ODD_WINDING_RULE NSEvenOddWindingRule
#endif

#if defined(__APPLE__) && defined(MAC_OS_X_VERSION_MAX_ALLOWED) && MAC_OS_X_VERSION_MAX_ALLOWED >= 101200
#define GSPS_COMPOSITING_SOURCE_OVER NSCompositingOperationSourceOver
#else
#define GSPS_COMPOSITING_SOURCE_OVER NSCompositeSourceOver
#endif

static BOOL
PSIsBuiltinOperator(NSString *name)
{
  static NSSet *operators = nil;
  if (operators == nil)
    {
      operators = [[NSSet alloc] initWithObjects:
        @"setpagedevice", @"currentpagedevice", @"showpage",
        @"findresource", @"defineresource", @"resourcestatus", nil];
    }
  return [operators containsObject:name];
}

@interface PSName : NSObject <NSCopying>
@property (nonatomic, copy) NSString *value;
@property (nonatomic) BOOL literal;
+ (instancetype)nameWithString:(NSString *)value literal:(BOOL)literal;
@end

@implementation PSName
+ (instancetype)nameWithString:(NSString *)value literal:(BOOL)literal
{
  PSName *name = [[self alloc] init];
  name.value = value;
  name.literal = literal;
  return name;
}
- (id)copyWithZone:(NSZone *)zone
{
  return [PSName nameWithString:_value literal:_literal];
}
- (NSString *)description
{
  return _literal ? [@"/" stringByAppendingString:_value] : _value;
}
@end

@interface PSProcedure : NSObject <NSCopying>
@property (nonatomic, strong) NSArray *objects;
+ (instancetype)procedureWithObjects:(NSArray *)objects;
@end

@implementation PSProcedure
+ (instancetype)procedureWithObjects:(NSArray *)objects
{
  PSProcedure *procedure = [[self alloc] init];
  procedure.objects = objects;
  return procedure;
}
- (id)copyWithZone:(NSZone *)zone
{
  return [PSProcedure procedureWithObjects:[[NSArray alloc] initWithArray:_objects copyItems:YES]];
}
- (NSString *)description
{
  return [NSString stringWithFormat:@"{%@}", [_objects componentsJoinedByString:@" "]];
}
@end

@interface PSRenderOperation : NSObject
@property (nonatomic, copy) NSString *type;
@property (nonatomic, strong) NSBezierPath *path;
@property (nonatomic, strong) NSColor *strokeColor;
@property (nonatomic, strong) NSColor *fillColor;
@property (nonatomic) CGFloat lineWidth;
@property (nonatomic, copy) NSArray *dash;
@property (nonatomic) CGFloat dashPhase;
@property (nonatomic) BOOL interpolate;
@property (nonatomic, strong) NSBezierPath *clipPath;
@property (nonatomic, strong) NSString *text;
@property (nonatomic, strong) NSFont *font;
@property (nonatomic) NSPoint point;
@property (nonatomic, copy) NSArray *previousClips;
@property (nonatomic, strong) NSImage *image;
@property (nonatomic, strong) NSAffineTransform *transform;
- (void)render;
@end

@implementation PSRenderOperation
- (void)render
{
  [NSGraphicsContext saveGraphicsState];
  for (NSBezierPath *clip in _previousClips) [clip addClip];
  if (_clipPath != nil)
    {
      [_clipPath addClip];
    }

  if ([_type isEqualToString:@"stroke"])
    {
      [_strokeColor setStroke];
      [_transform concat];
      [_path setLineWidth:_lineWidth];
      if (_dash.count)
        {
          CGFloat factor = 1;
#ifdef GNUSTEP
          // CairoGState's DPSsetdash multiplies lengths (but not the phase) by 1.4.
          if ([[NSGraphicsContext currentContext] isKindOfClass:NSClassFromString(@"CairoContext")])
            factor = 1 / 1.4;
#endif
          NSMutableData *storage = [NSMutableData dataWithLength:_dash.count * sizeof(CGFloat)];
          CGFloat *pattern = storage.mutableBytes;
          for (NSUInteger i = 0; i < _dash.count; i++) pattern[i] = [_dash[i] doubleValue] * factor;
          [_path setLineDash:pattern count:_dash.count phase:_dashPhase];
        }
      [_path stroke];
    }
  else if ([_type isEqualToString:@"fill"])
    {
      [_fillColor setFill];
      [_path fill];
    }
  else if ([_type isEqualToString:@"eofill"])
    {
      [_fillColor setFill];
      [_path setWindingRule:GSPS_EVEN_ODD_WINDING_RULE];
      [_path fill];
    }
  else if ([_type isEqualToString:@"show"])
    {
      NSDictionary *attrs = @{
        NSFontAttributeName: _font ?: [NSFont systemFontOfSize:12],
        NSForegroundColorAttributeName: _strokeColor ?: [NSColor blackColor]
      };
      if (_transform != nil)
        {
          NSAffineTransformStruct s = [_transform transformStruct];
          NSAffineTransform *textTransform = [NSAffineTransform transform];
          s.tX = _point.x;
          s.tY = _point.y;
          [textTransform setTransformStruct:s];
          [textTransform concat];

          [(_strokeColor ?: [NSColor blackColor]) set];
          [_text drawAtPoint:NSMakePoint(0, [_font descender]) withAttributes:attrs];
        }
      else
        {
          [(_strokeColor ?: [NSColor blackColor]) set];
          [_text drawAtPoint:_point withAttributes:attrs];
        }
    }
  else if ([_type isEqualToString:@"image"])
    {
      [_transform concat];
      [[NSGraphicsContext currentContext] setImageInterpolation:
        _interpolate ? NSImageInterpolationHigh : NSImageInterpolationNone];
      [_image drawInRect:NSMakeRect(0, 0, _image.size.width, _image.size.height)
                fromRect:NSZeroRect operation:GSPS_COMPOSITING_SOURCE_OVER fraction:1.0];
    }
  [NSGraphicsContext restoreGraphicsState];
}
@end

@interface PSParser : NSObject
@property (nonatomic, copy) NSString *source;
@property (nonatomic) NSUInteger index;
- (instancetype)initWithString:(NSString *)source;
@property (nonatomic) NSUInteger nesting;
- (id)parseObjectUntil:(NSString *)terminator;
- (NSData *)readHexBytes:(NSUInteger)count;
@end

@implementation PSParser
- (instancetype)initWithString:(NSString *)source
{
  if ((self = [super init]))
    {
      _source = source ?: @"";
      _index = 0;
    }
  return self;
}

- (unichar)peek
{
  return (_index < [_source length]) ? [_source characterAtIndex:_index] : 0;
}

- (unichar)get
{
  return (_index < [_source length]) ? [_source characterAtIndex:_index++] : 0;
}

- (void)skipWhitespaceAndComments
{
  while (_index < [_source length])
    {
      unichar c = [self peek];
      if (c == '%')
        {
          while (_index < [_source length] && [self peek] != '\n' && [self peek] != '\r')
            {
              _index++;
            }
        }
      else if (!c || [[NSCharacterSet whitespaceAndNewlineCharacterSet] characterIsMember:c])
        {
          _index++;
        }
      else
        {
          break;
        }
    }
}

- (BOOL)isDelimiter:(unichar)c
{
  return c == 0 || (c <= 127 && isspace(c)) || c == '(' || c == ')' || c == '<' || c == '>' ||
    c == '[' || c == ']' || c == '{' || c == '}' || c == '/' || c == '%';
}

- (id)parseObjectUntil:(NSString *)terminator
{
  [self skipWhitespaceAndComments];
  if (_index >= [_source length])
    {
      if (terminator) [NSException raise:@"syntaxerror" format:@"Missing %@", terminator];
      return nil;
    }

  unichar c = [self peek];
  if (terminator != nil && [terminator length] == 1 && c == [terminator characterAtIndex:0])
    {
      _index++;
      return nil;
    }
  if (c == '[' || c == ']')
    {
      _index++;
      return [PSName nameWithString:c == '[' ? @"[" : @"]" literal:NO];
    }
  if (c == '>' && _index + 1 < _source.length && [_source characterAtIndex:_index + 1] == '>')
    {
      _index += 2;
      return [PSName nameWithString:@">>" literal:NO];
    }
  if (c == ')' || c == '}' || c == '>')
    [NSException raise:@"syntaxerror" format:@"Unexpected %C", c];

  if (c == '(')
    {
      return [self parseString];
    }
  if (c == '/')
    {
      return [self parseName:YES];
    }
  if (c == '{')
    {
      return [self parseProcedure];
    }
  if (c == '<')
    {
      return [self parseAngleObject];
    }
  return [self parseAtom];
}

- (NSString *)parseString
{
  NSMutableString *result = [NSMutableString string];
  NSInteger depth = 0;
  [self get];
  depth++;
  while (_index < [_source length] && depth > 0)
    {
      unichar c = [self get];
      if (c == '\\')
        {
          if (_index >= [_source length])
            {
              break;
            }
          unichar e = [self get];
          switch (e)
            {
              case 'n': [result appendString:@"\n"]; break;
              case 'r': [result appendString:@"\r"]; break;
              case 't': [result appendString:@"\t"]; break;
              case 'b': [result appendString:@"\b"]; break;
              case 'f': [result appendString:@"\f"]; break;
              case '\n': case '\r': break;
              default:
                if (e >= '0' && e <= '7')
                  {
                    int value = e - '0';
                    int count = 1;
                    while (count < 3 && _index < [_source length])
                      {
                        unichar o = [self peek];
                        if (o < '0' || o > '7') break;
                        value = value * 8 + ([self get] - '0');
                        count++;
                      }
                    [result appendFormat:@"%c", value & 0xff];
                  }
                else
                  {
                    [result appendFormat:@"%C", e];
                  }
            }
        }
      else if (c == '(')
        {
          depth++;
          [result appendString:@"("];
        }
      else if (c == ')')
        {
          depth--;
          if (depth > 0)
            {
              [result appendString:@")"];
            }
        }
      else
        {
          [result appendFormat:@"%C", c];
        }
    }
  if (depth) [NSException raise:@"syntaxerror" format:@"Unterminated string"];
  return result;
}

- (PSName *)parseName:(BOOL)literal
{
  if (literal)
    {
      [self get];
    }
  NSUInteger start = _index;
  while (_index < [_source length] && ![self isDelimiter:[self peek]])
    {
      _index++;
    }
  NSString *name = [_source substringWithRange:NSMakeRange(start, _index - start)];
  return [PSName nameWithString:name literal:literal];
}

- (PSProcedure *)parseProcedure
{
  if (++_nesting > 256) [NSException raise:@"limitcheck" format:@"Procedures nested too deeply"];
  NSMutableArray *objects = [NSMutableArray array];
  [self get];
  id object = nil;
  while ((object = [self parseObjectUntil:@"}"]) != nil)
    {
      [objects addObject:object];
    }
  _nesting--;
  return [PSProcedure procedureWithObjects:objects];
}

- (id)parseAngleObject
{
  [self get];
  if ([self peek] == '<')
    {
      [self get];
      return [PSName nameWithString:@"<<" literal:NO];
    }
  return [self readHexBytes:NSUIntegerMax];
}

- (id)parseAtom
{
  NSUInteger start = _index;
  while (_index < [_source length] && ![self isDelimiter:[self peek]])
    {
      _index++;
    }
  NSString *atom = [_source substringWithRange:NSMakeRange(start, _index - start)];

  char *end = NULL;
  double value = strtod([atom UTF8String], &end);
  if (end != NULL && *end == '\0' && [atom length] > 0 &&
      (isdigit((int)[atom characterAtIndex:0]) || [atom hasPrefix:@"-"] || [atom hasPrefix:@"+"] || [atom hasPrefix:@"."]))
    {
      return @(value);
    }
  return [PSName nameWithString:atom literal:NO];
}

- (NSData *)readASCII85
{
  NSMutableData *result = [NSMutableData data];
  uint64_t value = 0;
  unsigned count = 0;
  while (_index < _source.length)
    {
      unichar c = [self get];
      if (c <= ' ') continue;
      BOOL end = c == '~';
      if (end)
        {
          if ([self get] != '>' || count == 1) break;
          if (!count) return result;
          for (unsigned i = count; i < 5; i++) value = value * 85 + 84;
        }
      else if (c == 'z' && !count) count = 5;
      else if (c >= '!' && c <= 'u')
        {
          value = value * 85 + c - '!';
          if (++count < 5) continue;
        }
      else break;
      if (value > UINT32_MAX) break;
      unsigned char bytes[] = {value >> 24, value >> 16, value >> 8, value};
      [result appendBytes:bytes length:count - 1];
      if (end) return result;
      count = 0;
      value = 0;
    }
  [NSException raise:@"ioerror" format:@"Invalid or incomplete ASCII85 data"];
  return nil;
}

- (NSString *)readLineWithLimit:(NSUInteger)limit complete:(BOOL *)complete
{
  NSUInteger start = _index;
  while (_index < _source.length && [self peek] != '\r' && [self peek] != '\n')
    {
      if (_index - start >= limit) [NSException raise:@"rangecheck" format:@"Short readline buffer"];
      _index++;
    }
  NSString *line = [_source substringWithRange:NSMakeRange(start, _index - start)];
  *complete = _index < _source.length;
  if (*complete && [self get] == '\r' && [self peek] == '\n') _index++;
  return line;
}

- (NSData *)readHexBytes:(NSUInteger)count
{
  NSMutableData *result = [NSMutableData data];
  int high = -1;
  while (_index < _source.length && result.length < count)
    {
      unichar c = [self get];
      if (c <= ' ') continue;
      if (c == '>') break;
      int digit = c >= '0' && c <= '9' ? c - '0' :
                  c >= 'A' && c <= 'F' ? c - 'A' + 10 :
                  c >= 'a' && c <= 'f' ? c - 'a' + 10 : -1;
      if (digit < 0) [NSException raise:@"syntaxerror" format:@"Invalid hex data"];
      if (high < 0) high = digit;
      else
        {
          unsigned char byte = high * 16 + digit;
          [result appendBytes:&byte length:1];
          high = -1;
        }
    }
  if (high >= 0)
    {
      unsigned char byte = high * 16;
      [result appendBytes:&byte length:1];
    }
  return result;
}
@end

@interface PSMark : NSObject
@end
@implementation PSMark
@end

@interface PSImageSource : NSObject
@property (nonatomic, strong) PSParser *file;
@property (nonatomic) BOOL ascii85;
@property (nonatomic, copy) NSString *compression;
- (NSData *)readData;
@end
@implementation PSImageSource
- (NSData *)readData
{
  return _ascii85 ? [_file readASCII85] : [_file readHexBytes:NSUIntegerMax];
}
@end

@interface PSInterpreter ()
@property (nonatomic, strong) NSMutableDictionary *resources;
@property (nonatomic) NSPoint glyphAdvance;
@property (nonatomic, strong) NSMutableArray *pages;
@property (nonatomic, readwrite) NSUInteger currentPageIndex;
@property (nonatomic, readwrite, strong) NSError *lastError;
@property (nonatomic) NSUInteger remainingSteps;
@property (nonatomic) NSUInteger depth;
@property (nonatomic, strong) PSParser *input;
@property (nonatomic, strong) NSMutableArray *pendingOperations;
@end

@implementation PSInterpreter

- (instancetype)init
{
  if ((self = [super init]))
    {
      self.operandStack = [NSMutableArray array];
      self.dictionaryStack = [NSMutableArray arrayWithObject:[NSMutableDictionary dictionary]];
      self.graphicsStack = [NSMutableArray array];
      self.graphicsState = [[PSGraphicsState alloc] init];
      self.resources = [NSMutableDictionary dictionary];
      // Keep the CMap declarations in the resource dictionary. CID glyph
      // composition is separate and is not supported by the Type 3 renderer.
      NSDictionary *definitions = @{
        @"begincmap": @"{}", @"endcmap": @"{}", @"usefont": @"{ pop }",
        @"begincodespacerange": @"{ pop /CodeSpaceRanges [ }",
        @"endcodespacerange": @"{ ] def }",
        @"begincidrange": @"{ pop /CIDRanges [ }",
        @"endcidrange": @"{ ] def }"
      };
      NSMutableDictionary *procSet = [NSMutableDictionary dictionary];
      for (NSString *key in definitions)
        {
          PSParser *parser = [[PSParser alloc] initWithString:definitions[key]];
          procSet[key] = [parser parseObjectUntil:nil];
        }
      _resources[@"ProcSet"] = [@{@"CIDInit": procSet} mutableCopy];
      self.pages = [NSMutableArray array];
      self.clipStack = [NSMutableArray array];
      self.pendingOperations = [NSMutableArray array];
      self.pageRect = NSMakeRect(0.0, 0.0, 612.0, 792.0);
      self.pageColor = [NSColor whiteColor];
      _exitFlag = NO;
    }
  return self;
}

- (id)pop
{
  id value = [_operandStack lastObject];
  if (value == nil)
    {
      [NSException raise:@"stackunderflow" format:@"Missing operand"];
    }
  [_operandStack removeLastObject];
  return value;
}

- (NSNumber *)popNumber
{
  id value = [self pop];
  if (![value isKindOfClass:[NSNumber class]])
    [NSException raise:@"typecheck" format:@"Expected a number, got %@", value];
  return value;
}

- (NSString *)popString
{
  id value = [self pop];
  if ([value isKindOfClass:[NSData class]])
    return [[NSString alloc] initWithData:value encoding:NSISOLatin1StringEncoding];
  if (![value isKindOfClass:[NSString class]])
    [NSException raise:@"typecheck" format:@"Expected a string"];
  return [value copy];
}

- (NSString *)keyForName:(id)obj
{
  if ([obj isKindOfClass:[PSName class]])
    {
      return ((PSName *)obj).value;
    }
  return [obj description];
}

- (id)lookupName:(NSString *)name
{
  for (NSUInteger i = _dictionaryStack.count; i > 0; i--)
    {
      id value = _dictionaryStack[i - 1][name];
      if (value != nil)
        {
          return value;
        }
    }
  return nil;
}

- (void)executeObjects:(NSArray *)objects
{
  if (++_depth > 256 || !_remainingSteps)
    [NSException raise:@"limitcheck" format:@"Execution limit exceeded"];
  _remainingSteps--;
  for (id object in objects)
    {
      if (_exitFlag)
        {
          break;
        }
      [self executeObject:object];
    }
  _depth--;
}

- (void)executeObject:(id)object
{
  if (object == nil || _exitFlag)
    {
      return;
    }
  if (!_remainingSteps) [NSException raise:@"limitcheck" format:@"Execution limit exceeded"];
  _remainingSteps--;
  if ([object isKindOfClass:[PSName class]])
    {
      PSName *name = object;
      if (name.literal)
        {
          [_operandStack addObject:name];
          return;
        }

      id value = [self lookupName:name.value];
      if (value != nil)
        {
          if ([value isKindOfClass:[PSProcedure class]])
            {
              [self executeObjects:((PSProcedure *)value).objects];
            }
          else
            {
              [_operandStack addObject:value];
            }
          return;
        }
      [self executeOperator:name.value];
      return;
    }
  [_operandStack addObject:object];
}

- (void)executeToken:(NSString *)token
{
  _depth = 0;
  // Allow large files to execute embedded glyph procedures, with a hard cap.
  _remainingSteps = 1000000 + 2 * MIN(token.length, 3000000u);
  _exitFlag = NO;
  self.lastError = nil;
  @try
    {
      // Interpret as we scan so currentfile can consume inline sample data.
      self.input = [[PSParser alloc] initWithString:token];
      id object;
      while (!_exitFlag && (object = [_input parseObjectUntil:nil]) != nil)
        @autoreleasepool { [self executeObject:object]; }
    }
  @catch (NSException *exception)
    {
      NSString *message = [NSString stringWithFormat:@"%@: %@", exception.name, exception.reason];
      self.lastError = [NSError errorWithDomain:@"GSPS" code:1
        userInfo:@{NSLocalizedDescriptionKey: message}];
      NSLog(@"PostScript error: %@", message);
    }
  @finally
    {
      self.input = nil;
    }
}

- (void)interpretString:(NSString *)source
{
  [self readPageRectFromDSC:source];
  [self executeToken:source];
}

- (void)interpretFileAtPath:(NSString *)path
{
  NSError *error = nil;
  NSString *content = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:&error];
  if (content == nil)
    {
      content = [NSString stringWithContentsOfFile:path encoding:NSISOLatin1StringEncoding error:&error];
    }
  if (content == nil)
    {
      self.lastError = error;
      NSLog(@"Error reading file: %@", error);
      return;
    }
  [self interpretString:content];
}

- (NSMutableArray *)renderOperations
{
  return _currentPageIndex < _pages.count ? _pages[_currentPageIndex][@"operations"] : _pendingOperations;
}

- (void)setRenderOperations:(NSMutableArray *)operations
{
  if (_currentPageIndex < _pages.count)
    _pages[_currentPageIndex] = @{@"rect": _pages[_currentPageIndex][@"rect"], @"operations": operations};
  else self.pendingOperations = operations;
}

- (NSUInteger)pageCount
{
  return _pages.count + (_pendingOperations.count || !_pages.count ? 1 : 0);
}

- (BOOL)selectPageAtIndex:(NSUInteger)index
{
  if (index >= self.pageCount) return NO;
  _currentPageIndex = index;
  [_renderView setNeedsDisplay:YES];
  return YES;
}

- (NSRect)currentPageRect
{
  return _currentPageIndex < _pages.count ? [_pages[_currentPageIndex][@"rect"] rectValue] : _pageRect;
}

- (void)render
{
  NSRect rect = self.currentPageRect;
  NSArray *operations = self.renderOperations;
  [NSGraphicsContext saveGraphicsState];
  NSAffineTransform *pageTransform = [NSAffineTransform transform];
  [pageTransform translateXBy:-NSMinX(rect) yBy:-NSMinY(rect)];
  [pageTransform concat];

  [_pageColor setFill];
  [NSBezierPath fillRect:rect];

  for (PSRenderOperation *operation in operations)
    {
      [operation render];
    }
  [NSGraphicsContext restoreGraphicsState];
}

- (NSPoint)transformPointX:(NSNumber *)x y:(NSNumber *)y
{
  return [_graphicsState.transform transformPoint:NSMakePoint([x doubleValue], [y doubleValue])];
}

- (NSPoint)transformDistanceX:(CGFloat)x y:(CGFloat)y
{
  NSPoint origin = [_graphicsState.transform transformPoint:NSZeroPoint];
  NSPoint point = [_graphicsState.transform transformPoint:NSMakePoint(x, y)];
  return NSMakePoint(point.x - origin.x, point.y - origin.y);
}

- (void)requireCurrentPoint
{
  if ([_graphicsState.path isEmpty])
    [NSException raise:@"nocurrentpoint" format:@"The current path has no point"];
}

- (NSAffineTransform *)inverseTransform
{
  NSAffineTransform *inverse = [_graphicsState.transform copy];
  [inverse invert];
  return inverse;
}

- (void)addPaintOperation:(NSString *)type path:(NSBezierPath *)path
{
  PSRenderOperation *operation = [[PSRenderOperation alloc] init];
  operation.type = type;
  operation.path = [path copy];
  if ([type isEqualToString:@"stroke"])
    {
      // Paths accumulate in device space. Stroke in the user space active at paint time.
      [operation.path transformUsingAffineTransform:[self inverseTransform]];
      operation.transform = [_graphicsState.transform copy];
      [operation.path setLineCapStyle:_graphicsState.lineCap];
      [operation.path setLineJoinStyle:_graphicsState.lineJoin];
      [operation.path setMiterLimit:_graphicsState.miterLimit];
      operation.dash = _graphicsState.dash;
      operation.dashPhase = _graphicsState.dashPhase;
    }
  operation.strokeColor = _graphicsState.strokeColor;
  operation.fillColor = _graphicsState.fillColor;
  operation.lineWidth = _graphicsState.lineWidth;
  operation.previousClips = _graphicsState.previousClips;
  operation.clipPath = [_graphicsState.clipPath copy];
  [_pendingOperations addObject:operation];
}

- (NSFont *)fontFromObject:(id)obj size:(CGFloat)size
{
  if ([obj isKindOfClass:[NSFont class]])
    {
      NSFontDescriptor *descriptor = [obj fontDescriptor];
      return [NSFont fontWithDescriptor:descriptor size:size] ?: obj;
    }
  NSString *name = [self keyForName:obj];
  if ([name hasPrefix:@"/"])
    {
      name = [name substringFromIndex:1];
    }
  NSFont *font = [NSFont fontWithName:name size:size];
  if (!font)
    {
      NSDictionary *substitutes = @{
        @"Times-Roman": @"NimbusRoman-Regular", @"Times-Italic": @"NimbusRoman-Italic",
        @"Times-Bold": @"NimbusRoman-Bold", @"Times-BoldItalic": @"NimbusRoman-BoldItalic",
        @"Helvetica": @"NimbusSans-Regular", @"Helvetica-Oblique": @"NimbusSans-Italic",
        @"Helvetica-Bold": @"NimbusSans-Bold", @"Helvetica-BoldOblique": @"NimbusSans-BoldItalic",
        @"Courier": @"NimbusMonoPS-Regular", @"Courier-Bold": @"NimbusMonoPS-Bold",
        @"Courier-Oblique": @"NimbusMonoPS-Italic", @"Courier-BoldOblique": @"NimbusMonoPS-BoldItalic"
      };
      if (substitutes[name]) font = [NSFont fontWithName:substitutes[name] size:size];
    }
  return font ?: [NSFont systemFontOfSize:size];
}

- (NSAffineTransform *)transformFromMatrixObject:(id)obj
{
  if ([obj isKindOfClass:[NSAffineTransform class]])
    {
      return obj;
    }
  if ([obj isKindOfClass:[NSArray class]] && [obj count] >= 6)
    {
      NSAffineTransformStruct s;
      s.m11 = [obj[0] doubleValue];
      s.m12 = [obj[1] doubleValue];
      s.m21 = [obj[2] doubleValue];
      s.m22 = [obj[3] doubleValue];
      s.tX = [obj[4] doubleValue];
      s.tY = [obj[5] doubleValue];
      NSAffineTransform *transform = [NSAffineTransform transform];
      [transform setTransformStruct:s];
      return transform;
    }
  return nil;
}

- (NSMutableArray *)matrixArrayFromTransform:(NSAffineTransform *)transform
{
  NSAffineTransformStruct s = [transform transformStruct];
  return [NSMutableArray arrayWithObjects:@(s.m11), @(s.m12), @(s.m21), @(s.m22), @(s.tX), @(s.tY), nil];
}

- (void)setPageRectFromLowerLeftX:(CGFloat)llx lowerLeftY:(CGFloat)lly
                      upperRightX:(CGFloat)urx upperRightY:(CGFloat)ury
{
  CGFloat width = urx - llx;
  CGFloat height = ury - lly;
  if (width > 0.0 && height > 0.0)
    {
      self.pageRect = NSMakeRect(llx, lly, width, height);
    }
}

- (void)readPageRectFromDSC:(NSString *)source
{
  NSArray *lines = [source componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]];
  NSValue *boundingBox = nil;
  for (NSString *line in lines)
    {
      NSString *prefix = nil;
      BOOL isPageBoundingBox = NO;
      if ([line hasPrefix:@"%%PageBoundingBox:"])
        {
          prefix = @"%%PageBoundingBox:";
          isPageBoundingBox = YES;
        }
      else if ([line hasPrefix:@"%%BoundingBox:"])
        {
          prefix = @"%%BoundingBox:";
        }

      if (prefix == nil)
        {
          continue;
        }

      NSString *values = [line substringFromIndex:[prefix length]];
      NSScanner *scanner = [NSScanner scannerWithString:values];
      double llx = 0.0, lly = 0.0, urx = 0.0, ury = 0.0;
      if ([scanner scanDouble:&llx] && [scanner scanDouble:&lly] &&
          [scanner scanDouble:&urx] && [scanner scanDouble:&ury])
        {
          NSRect rect = NSMakeRect(llx, lly, urx - llx, ury - lly);
          if (isPageBoundingBox)
            {
              [self setPageRectFromLowerLeftX:llx lowerLeftY:lly upperRightX:urx upperRightY:ury];
              return;
            }
          boundingBox = [NSValue valueWithRect:rect];
        }
    }
  if (boundingBox != nil)
    {
      NSRect rect = [boundingBox rectValue];
      [self setPageRectFromLowerLeftX:NSMinX(rect) lowerLeftY:NSMinY(rect)
                          upperRightX:NSMaxX(rect) upperRightY:NSMaxY(rect)];
    }
}

- (void)applyPageDeviceDictionary:(NSDictionary *)dictionary
{
  id pageSize = dictionary[@"PageSize"];
  if ([pageSize isKindOfClass:[NSArray class]] && [pageSize count] >= 2)
    {
      CGFloat width = [pageSize[0] doubleValue];
      CGFloat height = [pageSize[1] doubleValue];
      if (width > 0.0 && height > 0.0)
        {
          self.pageRect = NSMakeRect(0.0, 0.0, width, height);
        }
    }
}

- (NSData *)samplesFromSource:(id)source length:(NSUInteger)length
{
  if ([source isKindOfClass:[PSImageSource class]])
    {
      PSImageSource *stream = source;
      NSData *data = [stream readData];
      if ([stream.compression isEqualToString:@"FlateDecode"])
        {
          NSMutableData *decoded = [NSMutableData dataWithLength:length];
          uLongf size = length;
          if (uncompress(decoded.mutableBytes, &size, data.bytes, data.length) != Z_OK || size != length)
            [NSException raise:@"ioerror" format:@"Invalid Flate image"];
          return decoded;
        }
      if (data.length < length) [NSException raise:@"ioerror" format:@"Short image stream"];
      return data;
    }
  NSMutableData *bytes = [NSMutableData dataWithCapacity:length];
  while (bytes.length < length)
    {
      id chunk = source;
      if ([source isKindOfClass:[PSProcedure class]])
        {
          [self executeObjects:[source objects]];
          chunk = [self pop];
        }
      if ([chunk isKindOfClass:[NSString class]])
        chunk = [chunk dataUsingEncoding:NSISOLatin1StringEncoding];
      if (![chunk isKindOfClass:[NSData class]] || ![chunk length])
        [NSException raise:@"ioerror" format:@"Missing or unsupported image data"];
      [bytes appendBytes:[chunk bytes] length:MIN(length - bytes.length, [chunk length])];
    }
  return bytes;
}

- (void)paintImage:(NSString *)token
{
  BOOL mask = [token isEqualToString:@"imagemask"];
  NSInteger components = 1, bits = 8;
  BOOL inverted = NO, interpolate = NO;
  if ([token isEqualToString:@"colorimage"])
    {
      components = [[self popNumber] integerValue];
      if ([[self popNumber] boolValue] || (components != 1 && components != 3 && components != 4))
        [NSException raise:@"rangecheck" format:@"Expected interleaved gray, RGB or CMYK"];
    }
  id source = [self pop];
  NSInteger width, height;
  NSAffineTransform *matrix = nil;
  NSArray *decode = nil;
  if ([source isKindOfClass:[NSDictionary class]])
    {
      NSDictionary *dict = source;
      width = [dict[@"Width"] integerValue];
      height = [dict[@"Height"] integerValue];
      bits = mask ? 1 : [dict[@"BitsPerComponent"] integerValue];
      matrix = [self transformFromMatrixObject:dict[@"ImageMatrix"]];
      decode = dict[@"Decode"];
      interpolate = [dict[@"Interpolate"] boolValue];
      if (decode && decode.count != 2 && decode.count != 6 && decode.count != 8)
        [NSException raise:@"rangecheck" format:@"Invalid image Decode"];
      if (decode) components = decode.count / 2;
      source = dict[@"DataSource"];
    }
  else
    {
      if (![token isEqualToString:@"imagegray"])
        {
          matrix = [self transformFromMatrixObject:[self pop]];
          if (mask)
            {
              bits = 1;
              inverted = [[self popNumber] boolValue];
            }
          else bits = [[self popNumber] integerValue];
        }
      height = [[self popNumber] integerValue];
      width = [[self popNumber] integerValue];
      if ([token isEqualToString:@"imagegray"])
        {
          NSPoint origin = [[self inverseTransform] transformPoint:_graphicsState.currentPoint];
          matrix = [NSAffineTransform transform];
          [matrix translateXBy:-origin.x yBy:height + origin.y];
          [matrix scaleXBy:1 yBy:-1];
        }
    }
  if (!matrix || width <= 0 || height <= 0 || width > 16777216 / height ||
      (bits != 1 && bits != 2 && bits != 4 && bits != 8) || (mask && components != 1))
    [NSException raise:@"rangecheck" format:@"Invalid image dimensions, matrix or sample depth"];
  if ([source isKindOfClass:[PSImageSource class]] && [[source compression] isEqualToString:@"DCTDecode"])
    {
      PSImageSource *stream = source;
      NSData *jpeg = [stream readData];
      NSBitmapImageRep *rep = [NSBitmapImageRep imageRepWithData:jpeg];
      if (decode && ![decode isEqual:@[@0, @1, @0, @1, @0, @1]])
        [NSException raise:@"rangecheck" format:@"Unsupported JPEG Decode array"];
      if (rep.pixelsWide != width || rep.pixelsHigh != height || mask || components != 3 || bits != 8)
        [NSException raise:@"ioerror" format:@"Invalid or unsupported JPEG image"];
      [self addBitmap:rep matrix:matrix interpolate:interpolate];
      return;
    }
  NSUInteger stride = (width * components * bits + 7) / 8;
  NSData *data = [self samplesFromSource:source length:stride * height];
  const unsigned char *samples = data.bytes;
  NSBitmapImageRep *bitmap = [[NSBitmapImageRep alloc]
    initWithBitmapDataPlanes:NULL pixelsWide:width pixelsHigh:height
    bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO
    colorSpaceName:NSCalibratedRGBColorSpace bytesPerRow:width * 4 bitsPerPixel:32];
  unsigned char *rgba = bitmap.bitmapData;
  if (!rgba) [NSException raise:@"VMerror" format:@"Cannot allocate image"];
  CGFloat red = 0, green = 0, blue = 0;
  if (mask)
    [[_graphicsState.fillColor colorUsingColorSpaceName:NSCalibratedRGBColorSpace]
      getRed:&red green:&green blue:&blue alpha:NULL];
  unsigned maxSample = (1 << bits) - 1;
  for (NSInteger row = 0; row < height; row++)
    for (NSInteger col = 0; col < width; col++, rgba += 4)
      {
        CGFloat v[4] = {0};
        for (NSInteger c = 0; c < components; c++)
          {
            NSUInteger bit = (col * components + c) * bits;
            unsigned sample = samples[row * stride + bit / 8] >> (8 - bits - bit % 8);
            CGFloat fraction = (sample & maxSample) / (CGFloat)maxSample;
            CGFloat low = decode ? [decode[2*c] doubleValue] : 0;
            CGFloat high = decode ? [decode[2*c+1] doubleValue] : 1;
            v[c] = MIN(1, MAX(0, low + fraction * (high - low)));
          }
        if (mask)
          {
            BOOL paint = (v[0] >= 0.5) == inverted;
            rgba[0] = paint ? red * 255 : 0;
            rgba[1] = paint ? green * 255 : 0;
            rgba[2] = paint ? blue * 255 : 0;
            rgba[3] = paint ? 255 : 0;
          }
        else
          {
            for (NSInteger c = 0; c < 3; c++)
              rgba[c] = round(255 * (components == 4 ? MAX(0, 1 - v[c] - v[3]) :
                                     v[components == 1 ? 0 : c]));
            rgba[3] = 255;
          }
      }
  [self addBitmap:bitmap matrix:matrix interpolate:interpolate];
}

- (void)addBitmap:(NSBitmapImageRep *)bitmap matrix:(NSAffineTransform *)matrix interpolate:(BOOL)interpolate
{
  NSInteger width = bitmap.pixelsWide, height = bitmap.pixelsHigh;
  NSImage *image = [[NSImage alloc] initWithSize:NSMakeSize(width, height)];
  [image addRepresentation:bitmap];
  // AppKit draws from the bottom left. ImageMatrix maps user space to sample space.
  [matrix invert];
  NSAffineTransform *placement = [NSAffineTransform transform];
  [placement translateXBy:0 yBy:height];
  [placement scaleXBy:1 yBy:-1];
  [placement appendTransform:matrix];
  [placement appendTransform:_graphicsState.transform];
  PSRenderOperation *operation = [[PSRenderOperation alloc] init];
  operation.type = @"image";
  operation.image = image;
  operation.interpolate = interpolate;
  operation.transform = placement;
  operation.previousClips = _graphicsState.previousClips;
  operation.clipPath = [_graphicsState.clipPath copy];
  [_pendingOperations addObject:operation];
}

- (void)showType3String:(NSString *)text
{
  PSGraphicsState *state = _graphicsState;
  NSDictionary *font = state.type3Font;
  PSProcedure *build = font[@"BuildChar"];
  NSAffineTransform *matrix = [self transformFromMatrixObject:font[@"FontMatrix"]];
  for (NSUInteger i = 0; i < text.length; i++)
    {
      // BuildChar paints in glyph coordinates, with the origin at the pen.
      _graphicsState = [state copy];
      _graphicsState.path = [NSBezierPath bezierPath];
      NSAffineTransformStruct ctm = state.transform.transformStruct;
      ctm.tX = state.currentPoint.x;
      ctm.tY = state.currentPoint.y;
      [_graphicsState.transform setTransformStruct:ctm];
      [_graphicsState.transform prependTransform:matrix];
      _glyphAdvance = NSZeroPoint;
      [_operandStack addObjectsFromArray:@[font, @([text characterAtIndex:i])]];
      @try { [self executeObjects:build.objects]; }
      @finally { _graphicsState = state; }
      state.currentPoint = NSMakePoint(state.currentPoint.x + _glyphAdvance.x,
                                       state.currentPoint.y + _glyphAdvance.y);
      [state.path moveToPoint:state.currentPoint];
    }
}

- (void)executeOperator:(NSString *)token
{
  // Brackets and dictionary delimiters are executable. Evaluate their contents
  // on the operand stack, including expressions in procedures and image dictionaries.
  if ([token isEqualToString:@"["] || [token isEqualToString:@"<<"] || [token isEqualToString:@"mark"])
    [_operandStack addObject:[PSMark new]];
  else if ([token isEqualToString:@"]"] || [token isEqualToString:@">>"] ||
           [token isEqualToString:@"cleartomark"] || [token isEqualToString:@"counttomark"])
    {
      NSUInteger start = _operandStack.count;
      while (start && ![_operandStack[start - 1] isKindOfClass:[PSMark class]]) start--;
      if (!start) [NSException raise:@"unmatchedmark" format:@"Missing mark for %@", token];
      NSUInteger count = _operandStack.count - start;
      if ([token isEqualToString:@"counttomark"])
        {
          [_operandStack addObject:@(count)];
          return;
        }
      id result = nil;
      if ([token isEqualToString:@"]"])
        result = [[_operandStack subarrayWithRange:NSMakeRange(start, count)] mutableCopy];
      else if ([token isEqualToString:@">>"])
        {
          if (count % 2) [NSException raise:@"rangecheck" format:@"Unpaired dictionary key"];
          NSMutableDictionary *dict = [NSMutableDictionary dictionary];
          for (NSUInteger i = start; i < _operandStack.count; i += 2)
            dict[[self keyForName:_operandStack[i]]] = _operandStack[i + 1];
          result = dict;
        }
      [_operandStack removeObjectsInRange:NSMakeRange(start - 1, count + 1)];
      if (result) [_operandStack addObject:result];
    }
  else if ([token isEqualToString:@"true"])
    {
      [_operandStack addObject:@YES];
    }
  else if ([token isEqualToString:@"false"])
    {
      [_operandStack addObject:@NO];
    }
  else if ([token isEqualToString:@"null"])
    {
      [_operandStack addObject:[NSNull null]];
    }
  else if ([token isEqualToString:@"add"] || [token isEqualToString:@"sub"] ||
           [token isEqualToString:@"mul"] || [token isEqualToString:@"div"] ||
           [token isEqualToString:@"mod"])
    {
      NSNumber *b = [self popNumber];
      NSNumber *a = [self popNumber];
      double result = 0.0;
      if ([token isEqualToString:@"add"]) result = [a doubleValue] + [b doubleValue];
      else if ([token isEqualToString:@"sub"]) result = [a doubleValue] - [b doubleValue];
      else if ([token isEqualToString:@"mul"]) result = [a doubleValue] * [b doubleValue];
      else if ([b doubleValue] == 0) [NSException raise:@"undefinedresult" format:@"Division by zero"];
      else if ([token isEqualToString:@"div"]) result = [a doubleValue] / [b doubleValue];
      else result = fmod([a doubleValue], [b doubleValue]);
      [_operandStack addObject:@(result)];
    }
  else if ([token isEqualToString:@"neg"] || [token isEqualToString:@"abs"] ||
           [token isEqualToString:@"sqrt"] || [token isEqualToString:@"sin"] ||
           [token isEqualToString:@"cos"])
    {
      NSNumber *a = [self popNumber];
      double v = [a doubleValue];
      if ([token isEqualToString:@"neg"]) v = -v;
      else if ([token isEqualToString:@"abs"]) v = fabs(v);
      else if ([token isEqualToString:@"sqrt"]) v = sqrt(v);
      else if ([token isEqualToString:@"sin"]) v = sin(v * M_PI / 180.0);
      else v = cos(v * M_PI / 180.0);
      [_operandStack addObject:@(v)];
    }
  else if ([token isEqualToString:@"eq"] || [token isEqualToString:@"=="])
    {
      id b = [self pop];
      id a = [self pop];
      [_operandStack addObject:@([a isEqual:b])];
    }
  else if ([token isEqualToString:@"ne"])
    {
      id b = [self pop];
      id a = [self pop];
      [_operandStack addObject:@(![a isEqual:b])];
    }
  else if ([token isEqualToString:@"gt"] || [token isEqualToString:@"lt"] ||
           [token isEqualToString:@"ge"] || [token isEqualToString:@"le"])
    {
      NSNumber *b = [self popNumber];
      NSNumber *a = [self popNumber];
      BOOL result = NO;
      if ([token isEqualToString:@"gt"]) result = [a doubleValue] > [b doubleValue];
      else if ([token isEqualToString:@"lt"]) result = [a doubleValue] < [b doubleValue];
      else if ([token isEqualToString:@"ge"]) result = [a doubleValue] >= [b doubleValue];
      else result = [a doubleValue] <= [b doubleValue];
      [_operandStack addObject:@(result)];
    }
  else if ([token isEqualToString:@"and"] || [token isEqualToString:@"or"])
    {
      NSNumber *b = [self popNumber];
      NSNumber *a = [self popNumber];
      [_operandStack addObject:[token isEqualToString:@"and"] ? @([a boolValue] && [b boolValue]) : @([a boolValue] || [b boolValue])];
    }
  else if ([token isEqualToString:@"not"])
    {
      NSNumber *a = [self popNumber];
      [_operandStack addObject:@(![a boolValue])];
    }
  else if ([token isEqualToString:@"dup"])
    {
      id top = [self pop];
      [_operandStack addObjectsFromArray:@[top, top]];
    }
  else if ([token isEqualToString:@"exch"])
    {
      id b = [self pop];
      id a = [self pop];
      if (b && a)
        {
          [_operandStack addObject:b];
          [_operandStack addObject:a];
        }
    }
  else if ([token isEqualToString:@"pop"])
    {
      [self pop];
    }
  else if ([token isEqualToString:@"clear"])
    {
      [_operandStack removeAllObjects];
    }
  else if ([token isEqualToString:@"count"])
    {
      [_operandStack addObject:@([_operandStack count])];
    }
  else if ([token isEqualToString:@"roll"])
    {
      NSInteger shift = [[self popNumber] integerValue];
      NSInteger n = [[self popNumber] integerValue];
      if (n < 0 || (NSUInteger)n > _operandStack.count)
        [NSException raise:@"rangecheck" format:@"Invalid roll count"];
      if (!n) return;
      shift = ((shift % n) + n) % n;
      NSRange range = NSMakeRange(_operandStack.count - n, n);
      NSArray *tail = [_operandStack subarrayWithRange:range];
      for (NSInteger i = 0; i < n; i++)
        _operandStack[range.location + (i + shift) % n] = tail[i];
    }
  else if ([token isEqualToString:@"index"])
    {
      NSInteger index = [[self popNumber] integerValue];
      NSUInteger count = [_operandStack count];
      if (index >= 0 && (NSUInteger)index < count)
        {
          [_operandStack addObject:_operandStack[count - index - 1]];
        }
      else [NSException raise:@"rangecheck" format:@"Invalid stack index"];
    }
  else if ([token isEqualToString:@"copy"])
    {
      id value = [self pop];
      if ([value isKindOfClass:[NSNumber class]])
        {
          NSInteger count = [value integerValue];
          NSUInteger stackCount = [_operandStack count];
          if (count > 0 && (NSUInteger)count <= stackCount)
            {
              NSArray *tail = [_operandStack subarrayWithRange:NSMakeRange(stackCount - count, count)];
              [_operandStack addObjectsFromArray:tail];
            }
        }
      else if ([value respondsToSelector:@selector(mutableCopy)])
        {
          [_operandStack addObject:[value mutableCopy]];
        }
      else if (value != nil)
        {
          [_operandStack addObject:value];
        }
    }
  else if ([token isEqualToString:@"stack"] || [token isEqualToString:@"pstack"])
    {
      NSLog(@"--- Stack ---");
      for (id object in [_operandStack reverseObjectEnumerator])
        {
          NSLog(@"%@", object);
        }
    }
  else if ([token isEqualToString:@"="] || [token isEqualToString:@"print"])
    {
      NSLog(@"%@", [self pop]);
    }
  else if ([token isEqualToString:@"cvs"])
    {
      id buffer = [self pop];
      id value = [self pop];
      NSString *text = [self keyForName:value];
      if ([value isKindOfClass:[NSNumber class]] && floor([value doubleValue]) != [value doubleValue])
        text = [NSString stringWithFormat:@"%.6g", [value doubleValue]];
      if (![buffer isKindOfClass:[NSString class]])
        [NSException raise:@"typecheck" format:@"Expected cvs string"];
      if (text.length > [buffer length])
        [NSException raise:@"rangecheck" format:@"Short cvs buffer"];
      if ([buffer isKindOfClass:[NSMutableString class]])
        [buffer replaceCharactersInRange:NSMakeRange(0, text.length) withString:text];
      [_operandStack addObject:text];
    }
  else if ([token isEqualToString:@"round"] || [token isEqualToString:@"cvi"])
    {
      double n = [[self popNumber] doubleValue];
      [_operandStack addObject:@([token isEqualToString:@"round"] ? floor(n + 0.5) : trunc(n))];
    }
  else if ([token isEqualToString:@"languagelevel"]) [_operandStack addObject:@1];
  else if ([token isEqualToString:@"product"]) [_operandStack addObject:@"GSPS"];
  else if ([token isEqualToString:@"version"]) [_operandStack addObject:@"0.1.0"];
  else if ([token isEqualToString:@"revision"] || [token isEqualToString:@"serialnumber"])
    [_operandStack addObject:@0];
  else if ([token isEqualToString:@"array"])
    {
      NSInteger count = [[self popNumber] integerValue];
      NSMutableArray *array = [NSMutableArray arrayWithCapacity:MAX(count, 0)];
      for (NSInteger i = 0; i < count; i++) [array addObject:[NSNull null]];
      [_operandStack addObject:array];
    }
  else if ([token isEqualToString:@"string"])
    {
      NSInteger count = [[self popNumber] integerValue];
      NSMutableString *string = [NSMutableString stringWithCapacity:MAX(count, 0)];
      for (NSInteger i = 0; i < count; i++) [string appendFormat:@"%C", (unichar)0];
      [_operandStack addObject:string];
    }
  else if ([token isEqualToString:@"length"])
    {
      id obj = [self pop];
      if ([obj respondsToSelector:@selector(length)])
        [_operandStack addObject:@([obj length])];
      else if ([obj respondsToSelector:@selector(count)])
        [_operandStack addObject:@([obj count])];
    }
  else if ([token isEqualToString:@"get"])
    {
      id key = [self pop];
      id container = [self pop];
      if ([container isKindOfClass:[NSArray class]])
        {
          NSInteger index = [key integerValue];
          if (index >= 0 && (NSUInteger)index < [container count])
            {
              [_operandStack addObject:container[index]];
            }
          else
            {
              [_operandStack addObject:[NSNull null]];
            }
        }
      else if ([container isKindOfClass:[NSDictionary class]])
        [_operandStack addObject:container[[self keyForName:key]] ?: [NSNull null]];
      else if ([container isKindOfClass:[NSString class]])
        {
          NSInteger index = [key integerValue];
          if (index >= 0 && (NSUInteger)index < [container length])
            {
              [_operandStack addObject:@([(NSString *)container characterAtIndex:index])];
            }
          else
            {
              [_operandStack addObject:@0];
            }
        }
    }
  else if ([token isEqualToString:@"put"])
    {
      id value = [self pop];
      id key = [self pop];
      id container = [self pop];
      if ([container isKindOfClass:[NSMutableArray class]])
        {
          NSInteger index = [key integerValue];
          if (index >= 0 && (NSUInteger)index < [container count])
            {
              ((NSMutableArray *)container)[index] = value ?: [NSNull null];
            }
        }
      else if ([container isKindOfClass:[NSMutableDictionary class]])
        ((NSMutableDictionary *)container)[[self keyForName:key]] = value;
    }
  else if ([token isEqualToString:@"aload"])
    {
      id array = [self pop];
      if ([array isKindOfClass:[NSArray class]])
        {
          [_operandStack addObjectsFromArray:array];
          [_operandStack addObject:array];
        }
    }
  else if ([token isEqualToString:@"astore"])
    {
      NSMutableArray *array = [self pop];
      for (NSInteger i = [array count] - 1; i >= 0; i--)
        {
          array[i] = [self pop] ?: [NSNull null];
        }
      [_operandStack addObject:array];
    }
  else if ([token isEqualToString:@"substring"] || [token isEqualToString:@"getinterval"])
    {
      NSInteger length = [[self popNumber] integerValue];
      NSInteger start = [[self popNumber] integerValue];
      NSString *string = [self popString];
      if (start >= 0 && length >= 0 && start + length <= (NSInteger)[string length])
        [_operandStack addObject:[string substringWithRange:NSMakeRange(start, length)]];
      else
        [_operandStack addObject:@""];
    }
  else if ([token isEqualToString:@"concat"])
    {
      id b = [self pop];
      NSAffineTransform *matrix = [self transformFromMatrixObject:b];
      if (matrix != nil)
        {
          [_graphicsState.transform prependTransform:matrix];
        }
      else
        {
          id a = [self pop];
          [_operandStack addObject:[[a description] stringByAppendingString:[b description]]];
        }
    }
  else if ([token isEqualToString:@"token"])
    {
      NSString *string = [self pop];
      PSParser *parser = [[PSParser alloc] initWithString:string];
      id object = [parser parseObjectUntil:nil];
      if (object)
        [_operandStack addObjectsFromArray:@[[string substringFromIndex:parser.index], object, @YES]];
      else [_operandStack addObject:@NO];
    }
  else if ([token isEqualToString:@"findresource"] || [token isEqualToString:@"defineresource"] ||
           [token isEqualToString:@"resourcestatus"])
    {
      NSString *category = [self keyForName:[self pop]];
      BOOL define = [token isEqualToString:@"defineresource"];
      id instance = define ? [self pop] : nil;
      NSString *key = [self keyForName:[self pop]];
      if (define)
        {
          if (!_resources[category]) _resources[category] = [NSMutableDictionary dictionary];
          _resources[category][key] = instance;
        }
      instance = _resources[category][key];
      if ([token isEqualToString:@"resourcestatus"])
        [_operandStack addObjectsFromArray:instance ? @[@0, @(-1), @YES] : @[@NO]];
      else if (instance) [_operandStack addObject:instance];
      else [NSException raise:@"undefinedresource" format:@"Missing %@ resource %@", category, key];
    }
  else if ([token isEqualToString:@"dict"])
    {
      [self pop];
      [_operandStack addObject:[NSMutableDictionary dictionary]];
    }
  else if ([token isEqualToString:@"begin"])
    {
      id dict = [self pop];
      if ([dict isKindOfClass:[NSMutableDictionary class]])
        [_dictionaryStack addObject:dict];
      else if ([dict isKindOfClass:[NSDictionary class]])
        [_dictionaryStack addObject:[dict mutableCopy]];
    }
  else if ([token isEqualToString:@"end"])
    {
      if ([_dictionaryStack count] > 1) [_dictionaryStack removeLastObject];
    }
  else if ([token isEqualToString:@"def"])
    {
      id value = [self pop];
      NSString *key = [self keyForName:[self pop]];
      ((NSMutableDictionary *)[_dictionaryStack lastObject])[key] = value ?: [NSNull null];
    }
  else if ([token isEqualToString:@"load"])
    {
      id value = [self lookupName:[self keyForName:[self pop]]];
      if (value != nil) [_operandStack addObject:value];
    }
  else if ([token isEqualToString:@"where"])
    {
      NSString *key = [self keyForName:[self pop]];
      for (NSDictionary *dict in [_dictionaryStack reverseObjectEnumerator])
        {
          if (dict[key] != nil)
            {
              [_operandStack addObject:dict];
              [_operandStack addObject:@YES];
              return;
            }
        }
      if (PSIsBuiltinOperator(key))
        {
          [_operandStack addObject:[_dictionaryStack firstObject]];
          [_operandStack addObject:@YES];
          return;
        }
      [_operandStack addObject:@NO];
    }
  else if ([token isEqualToString:@"known"])
    {
      NSString *key = [self keyForName:[self pop]];
      NSDictionary *dict = [self pop];
      [_operandStack addObject:@(dict[key] != nil)];
    }
  else if ([token isEqualToString:@"currentdict"])
    {
      [_operandStack addObject:[_dictionaryStack lastObject]];
    }
  else if ([token isEqualToString:@"currentpagedevice"])
    {
      [_operandStack addObject:[NSMutableDictionary dictionaryWithObject:
        [NSMutableArray arrayWithObjects:@(NSWidth(_pageRect)), @(NSHeight(_pageRect)), nil]
                                                         forKey:@"PageSize"]];
    }
  else if ([token isEqualToString:@"setpagedevice"])
    {
      id dictionary = [self pop];
      if ([dictionary isKindOfClass:[NSDictionary class]])
        {
          [self applyPageDeviceDictionary:dictionary];
        }
    }
  else if ([token isEqualToString:@"type"])
    {
      id obj = [self pop];
      NSString *type = @"unknown";
      if ([obj isKindOfClass:[NSNumber class]]) type = @"numbertype";
      else if ([obj isKindOfClass:[NSString class]]) type = @"stringtype";
      else if ([obj isKindOfClass:[PSName class]]) type = @"nametype";
      else if ([obj isKindOfClass:[PSProcedure class]]) type = @"arraytype";
      else if ([obj isKindOfClass:[NSArray class]]) type = @"arraytype";
      else if ([obj isKindOfClass:[NSDictionary class]]) type = @"dicttype";
      [_operandStack addObject:[PSName nameWithString:type literal:YES]];
    }
  else if ([token isEqualToString:@"cvx"])
    {
      id obj = [self pop];
      if ([obj isKindOfClass:[NSArray class]])
        [_operandStack addObject:[PSProcedure procedureWithObjects:obj]];
      else if ([obj isKindOfClass:[PSName class]])
        {
          ((PSName *)obj).literal = NO;
          [_operandStack addObject:obj];
        }
      else
        [_operandStack addObject:obj];
    }
  else if ([token isEqualToString:@"cvlit"])
    {
      id obj = [self pop];
      if ([obj isKindOfClass:[PSProcedure class]])
        [_operandStack addObject:((PSProcedure *)obj).objects];
      else if ([obj isKindOfClass:[PSName class]])
        {
          ((PSName *)obj).literal = YES;
          [_operandStack addObject:obj];
        }
      else
        [_operandStack addObject:obj];
    }
  else if ([token isEqualToString:@"exec"])
    {
      id obj = [self pop];
      if ([obj isKindOfClass:[PSProcedure class]])
        [self executeObjects:((PSProcedure *)obj).objects];
      else
        [self executeObject:obj];
    }
  else if ([token isEqualToString:@"bind"] || [token isEqualToString:@"readonly"] ||
           [token isEqualToString:@"executeonly"] || [token isEqualToString:@"noaccess"])
    {
      /* Access attributes are not enforced; keep the operand usable. */
    }
  else if ([token isEqualToString:@"if"])
    {
      PSProcedure *procedure = [self pop];
      NSNumber *condition = [self popNumber];
      if ([condition boolValue] && [procedure isKindOfClass:[PSProcedure class]])
        [self executeObjects:procedure.objects];
    }
  else if ([token isEqualToString:@"ifelse"])
    {
      PSProcedure *elseProc = [self pop];
      PSProcedure *thenProc = [self pop];
      NSNumber *condition = [self popNumber];
      PSProcedure *procedure = [condition boolValue] ? thenProc : elseProc;
      if ([procedure isKindOfClass:[PSProcedure class]])
        [self executeObjects:procedure.objects];
    }
  else if ([token isEqualToString:@"forall"])
    {
      PSProcedure *procedure = [self pop];
      NSDictionary *dict = [self pop];
      if (![dict isKindOfClass:[NSDictionary class]])
        [NSException raise:@"typecheck" format:@"Expected dictionary for forall"];
      for (NSString *key in dict.allKeys)
        {
          [_operandStack addObjectsFromArray:@[[PSName nameWithString:key literal:YES], dict[key]]];
          [self executeObjects:procedure.objects];
          if (_exitFlag) break;
        }
      _exitFlag = NO;
    }
  else if ([token isEqualToString:@"repeat"])
    {
      PSProcedure *procedure = [self pop];
      NSInteger count = [[self popNumber] integerValue];
      for (NSInteger i = 0; i < count && !_exitFlag; i++)
        [self executeObjects:procedure.objects];
      _exitFlag = NO;
    }
  else if ([token isEqualToString:@"for"])
    {
      PSProcedure *procedure = [self pop];
      double limit = [[self popNumber] doubleValue];
      double increment = [[self popNumber] doubleValue];
      if (increment == 0) [NSException raise:@"rangecheck" format:@"Zero for increment"];
      double start = [[self popNumber] doubleValue];
      for (double i = start; increment >= 0 ? i <= limit : i >= limit; i += increment)
        {
          [_operandStack addObject:@(i)];
          [self executeObjects:procedure.objects];
          if (_exitFlag) break;
        }
      _exitFlag = NO;
    }
  else if ([token isEqualToString:@"loop"])
    {
      PSProcedure *procedure = [self pop];
      while (!_exitFlag)
        [self executeObjects:procedure.objects];
      _exitFlag = NO;
    }
  else if ([token isEqualToString:@"exit"])
    {
      _exitFlag = YES;
    }
  else if ([token isEqualToString:@"save"])
    {
      NSDictionary *state = @{
        @"graphics": [_graphicsState copy],
        @"dicts": [[NSArray alloc] initWithArray:_dictionaryStack copyItems:YES]
      };
      [_operandStack addObject:state];
    }
  else if ([token isEqualToString:@"restore"])
    {
      NSDictionary *state = [self pop];
      _graphicsState = state[@"graphics"];
      _dictionaryStack = [state[@"dicts"] mutableCopy];
    }
  else if ([token isEqualToString:@"gsave"])
    {
      [_graphicsStack addObject:[_graphicsState copy]];
    }
  else if ([token isEqualToString:@"grestore"])
    {
      if ([_graphicsStack count] > 0)
        {
          _graphicsState = [_graphicsStack lastObject];
          [_graphicsStack removeLastObject];
        }
    }
  else if ([token isEqualToString:@"newpath"])
    {
      _graphicsState.path = [NSBezierPath bezierPath];
    }
  else if ([token isEqualToString:@"moveto"])
    {
      NSNumber *y = [self popNumber];
      NSNumber *x = [self popNumber];
      NSPoint point = [self transformPointX:x y:y];
      _graphicsState.currentPoint = point;
      [_graphicsState.path moveToPoint:point];
    }
  else if ([token isEqualToString:@"lineto"])
    {
      [self requireCurrentPoint];
      NSNumber *y = [self popNumber];
      NSNumber *x = [self popNumber];
      NSPoint point = [self transformPointX:x y:y];
      _graphicsState.currentPoint = point;
      [_graphicsState.path lineToPoint:point];
    }
  else if ([token isEqualToString:@"rmoveto"] || [token isEqualToString:@"rlineto"])
    {
      [self requireCurrentPoint];
      NSNumber *dy = [self popNumber];
      NSNumber *dx = [self popNumber];
      NSPoint delta = [self transformDistanceX:dx.doubleValue y:dy.doubleValue];
      NSPoint point = NSMakePoint(_graphicsState.currentPoint.x + delta.x,
                                  _graphicsState.currentPoint.y + delta.y);
      _graphicsState.currentPoint = point;
      if ([token isEqualToString:@"rmoveto"]) [_graphicsState.path moveToPoint:point];
      else [_graphicsState.path lineToPoint:point];
    }
  else if ([token isEqualToString:@"curveto"] || [token isEqualToString:@"rcurveto"])
    {
      [self requireCurrentPoint];
      NSNumber *y3 = [self popNumber], *x3 = [self popNumber];
      NSNumber *y2 = [self popNumber], *x2 = [self popNumber];
      NSNumber *y1 = [self popNumber], *x1 = [self popNumber];
      NSAffineTransform *matrix = _graphicsState.transform;
      if ([token isEqualToString:@"rcurveto"])
        {
          NSAffineTransformStruct values = matrix.transformStruct;
          values.tX = _graphicsState.currentPoint.x;
          values.tY = _graphicsState.currentPoint.y;
          matrix = [NSAffineTransform transform];
          [matrix setTransformStruct:values];
        }
      NSPoint p1 = [matrix transformPoint:NSMakePoint(x1.doubleValue, y1.doubleValue)];
      NSPoint p2 = [matrix transformPoint:NSMakePoint(x2.doubleValue, y2.doubleValue)];
      NSPoint p3 = [matrix transformPoint:NSMakePoint(x3.doubleValue, y3.doubleValue)];
      [_graphicsState.path curveToPoint:p3 controlPoint1:p1 controlPoint2:p2];
      _graphicsState.currentPoint = p3;
    }
  else if ([token isEqualToString:@"closepath"])
    {
      if (![_graphicsState.path isEmpty])
        {
          [_graphicsState.path closePath];
          _graphicsState.currentPoint = [_graphicsState.path currentPoint];
        }
    }
  else if ([token isEqualToString:@"currentpoint"])
    {
      [self requireCurrentPoint];
      NSPoint point = [[self inverseTransform] transformPoint:_graphicsState.currentPoint];
      [_operandStack addObjectsFromArray:@[@(point.x), @(point.y)]];
    }
  else if ([token isEqualToString:@"transform"] || [token isEqualToString:@"dtransform"] ||
           [token isEqualToString:@"itransform"] || [token isEqualToString:@"idtransform"])
    {
      NSAffineTransform *matrix = _graphicsState.transform;
      if ([[_operandStack lastObject] isKindOfClass:[NSArray class]])
        matrix = [self transformFromMatrixObject:[self pop]];
      if ([token hasPrefix:@"i"])
        {
          matrix = [matrix copy];
          [matrix invert];
        }
      CGFloat y = [[self popNumber] doubleValue], x = [[self popNumber] doubleValue];
      NSPoint point = [matrix transformPoint:NSMakePoint(x, y)];
      if ([token hasSuffix:@"dtransform"])
        {
          NSPoint origin = [matrix transformPoint:NSZeroPoint];
          point.x -= origin.x;
          point.y -= origin.y;
        }
      [_operandStack addObjectsFromArray:@[@(point.x), @(point.y)]];
    }
  else if ([token isEqualToString:@"arc"] || [token isEqualToString:@"arcn"])
    {
      NSNumber *a2 = [self popNumber], *a1 = [self popNumber], *r = [self popNumber];
      NSNumber *y = [self popNumber], *x = [self popNumber];
      NSPoint center = NSMakePoint(x.doubleValue, y.doubleValue);
      [_graphicsState.path transformUsingAffineTransform:[self inverseTransform]];
      [_graphicsState.path appendBezierPathWithArcWithCenter:center radius:[r doubleValue]
                                                  startAngle:[a1 doubleValue] endAngle:[a2 doubleValue]
                                                   clockwise:[token isEqualToString:@"arcn"]];
      [_graphicsState.path transformUsingAffineTransform:_graphicsState.transform];
      _graphicsState.currentPoint = [_graphicsState.path currentPoint];
    }
  else if ([token isEqualToString:@"pathbbox"])
    {
      [self requireCurrentPoint];
      NSBezierPath *path = [_graphicsState.path copy];
      [path transformUsingAffineTransform:[self inverseTransform]];
      NSRect bounds = [path controlPointBounds];
      [_operandStack addObject:@(NSMinX(bounds))];
      [_operandStack addObject:@(NSMinY(bounds))];
      [_operandStack addObject:@(NSMaxX(bounds))];
      [_operandStack addObject:@(NSMaxY(bounds))];
    }
  else if ([token isEqualToString:@"stroke"] || [token isEqualToString:@"fill"] || [token isEqualToString:@"eofill"])
    {
      [self addPaintOperation:token path:_graphicsState.path];
      _graphicsState.path = [NSBezierPath bezierPath];
    }
  else if ([token isEqualToString:@"rectfill"] || [token isEqualToString:@"rectstroke"] ||
           [token isEqualToString:@"rectclip"])
    {
      NSNumber *h = [self popNumber], *w = [self popNumber], *y = [self popNumber], *x = [self popNumber];
      NSBezierPath *path = [NSBezierPath bezierPathWithRect:
        NSMakeRect(x.doubleValue, y.doubleValue, w.doubleValue, h.doubleValue)];
      [path transformUsingAffineTransform:_graphicsState.transform];
      if ([token isEqualToString:@"rectclip"])
        {
          _graphicsState.path = path;
          [self executeOperator:@"clip"];
          _graphicsState.path = [NSBezierPath bezierPath];
        }
      else [self addPaintOperation:[token substringFromIndex:4] path:path];
    }
  else if ([token isEqualToString:@"setlinecap"] || [token isEqualToString:@"setlinejoin"])
    {
      NSInteger style = [[self popNumber] integerValue];
      if (style < 0 || style > 2) [NSException raise:@"rangecheck" format:@"Invalid line style"];
      if ([token isEqualToString:@"setlinecap"]) _graphicsState.lineCap = style;
      else _graphicsState.lineJoin = style;
    }
  else if ([token isEqualToString:@"setmiterlimit"])
    {
      CGFloat limit = [[self popNumber] doubleValue];
      if (limit < 1) [NSException raise:@"rangecheck" format:@"Invalid miter limit"];
      _graphicsState.miterLimit = limit;
    }
  else if ([token isEqualToString:@"setdash"])
    {
      CGFloat phase = [[self popNumber] doubleValue];
      NSArray *dash = [self pop];
      if (![dash isKindOfClass:[NSArray class]])
        [NSException raise:@"typecheck" format:@"Expected dash array"];
      CGFloat total = 0;
      for (NSNumber *length in dash)
        {
          if (![length isKindOfClass:[NSNumber class]] || length.doubleValue < 0)
            [NSException raise:@"rangecheck" format:@"Invalid dash length"];
          total += length.doubleValue;
        }
      if (dash.count && !total) [NSException raise:@"rangecheck" format:@"Empty dash cycle"];
      _graphicsState.dash = dash;
      _graphicsState.dashPhase = phase;
    }
  else if ([token isEqualToString:@"currentdash"])
    [_operandStack addObjectsFromArray:@[[_graphicsState.dash mutableCopy], @(_graphicsState.dashPhase)]];
  else if ([token isEqualToString:@"currentlinewidth"]) [_operandStack addObject:@(_graphicsState.lineWidth)];
  else if ([token isEqualToString:@"currentlinecap"]) [_operandStack addObject:@(_graphicsState.lineCap)];
  else if ([token isEqualToString:@"currentlinejoin"]) [_operandStack addObject:@(_graphicsState.lineJoin)];
  else if ([token isEqualToString:@"currentmiterlimit"]) [_operandStack addObject:@(_graphicsState.miterLimit)];
  else if ([token isEqualToString:@"setlinewidth"])
    {
      _graphicsState.lineWidth = fabs([[self popNumber] doubleValue]);
    }
  else if ([token isEqualToString:@"setcolorspace"])
    {
      NSString *space = [self keyForName:[self pop]];
      if ([space isEqualToString:@"DeviceRGB"]) _graphicsState.colorComponents = 3;
      else if ([space isEqualToString:@"DeviceGray"]) _graphicsState.colorComponents = 1;
      else if ([space isEqualToString:@"DeviceCMYK"]) _graphicsState.colorComponents = 4;
      else [NSException raise:@"undefined" format:@"Unsupported color space %@", space];
    }
  else if ([token isEqualToString:@"setcolor"])
    {
      [self executeOperator:_graphicsState.colorComponents == 3 ? @"setrgbcolor" :
                            _graphicsState.colorComponents == 4 ? @"setcmykcolor" : @"setgray"];
    }
  else if ([token isEqualToString:@"setflat"] || [token isEqualToString:@"setoverprint"] ||
           [token isEqualToString:@"settransfer"])
    {
      // AppKit preview uses its own curve tolerance and screen color conversion.
      [self pop];
    }
  else if ([token isEqualToString:@"setcmykcolor"])
    {
      _graphicsState.colorComponents = 4;
      CGFloat k = [[self popNumber] doubleValue], y = [[self popNumber] doubleValue];
      CGFloat m = [[self popNumber] doubleValue], c = [[self popNumber] doubleValue];
      NSColor *color = [NSColor colorWithCalibratedRed:MAX(0, 1 - c - k)
        green:MAX(0, 1 - m - k) blue:MAX(0, 1 - y - k) alpha:1];
      _graphicsState.strokeColor = color;
      _graphicsState.fillColor = color;
    }
  else if ([token isEqualToString:@"setgray"])
    {
      _graphicsState.colorComponents = 1;
      CGFloat g = [[self popNumber] doubleValue];
      NSColor *color = [NSColor colorWithCalibratedWhite:g alpha:1.0];
      _graphicsState.strokeColor = color;
      _graphicsState.fillColor = color;
    }
  else if ([token isEqualToString:@"setrgbcolor"])
    {
      _graphicsState.colorComponents = 3;
      CGFloat b = [[self popNumber] doubleValue];
      CGFloat g = [[self popNumber] doubleValue];
      CGFloat r = [[self popNumber] doubleValue];
      NSColor *color = [NSColor colorWithCalibratedRed:r green:g blue:b alpha:1.0];
      _graphicsState.strokeColor = color;
      _graphicsState.fillColor = color;
    }
  else if ([token isEqualToString:@"sethsbcolor"])
    {
      _graphicsState.colorComponents = 3;
      CGFloat b = [[self popNumber] doubleValue];
      CGFloat s = [[self popNumber] doubleValue];
      CGFloat h = [[self popNumber] doubleValue];
      NSColor *color = [NSColor colorWithCalibratedHue:h saturation:s brightness:b alpha:1.0];
      _graphicsState.strokeColor = color;
      _graphicsState.fillColor = color;
    }
  else if ([token isEqualToString:@"clip"] || [token isEqualToString:@"eoclip"])
    {
      if (_graphicsState.clipPath)
        _graphicsState.previousClips = [_graphicsState.previousClips arrayByAddingObject:_graphicsState.clipPath];
      _graphicsState.clipPath = [_graphicsState.path copy];
      if ([token isEqualToString:@"eoclip"]) [_graphicsState.clipPath setWindingRule:GSPS_EVEN_ODD_WINDING_RULE];
    }
  else if ([token isEqualToString:@"initclip"])
    {
      _graphicsState.clipPath = nil;
      _graphicsState.previousClips = @[];
    }
  else if ([token isEqualToString:@"clippath"])
    {
      _graphicsState.path = [_graphicsState.clipPath copy] ?: [NSBezierPath bezierPathWithRect:_pageRect];
      if (![_graphicsState.path isEmpty]) _graphicsState.currentPoint = [_graphicsState.path currentPoint];
    }
  else if ([token isEqualToString:@"translate"])
    {
      NSNumber *ty = [self popNumber], *tx = [self popNumber];
      [_graphicsState.transform translateXBy:[tx doubleValue] yBy:[ty doubleValue]];
    }
  else if ([token isEqualToString:@"concatmatrix"])
    {
      NSMutableArray *result = [self pop];
      NSAffineTransform *second = [self transformFromMatrixObject:[self pop]];
      NSAffineTransform *first = [self transformFromMatrixObject:[self pop]];
      if (!first || !second || ![result isKindOfClass:[NSMutableArray class]] || result.count != 6)
        [NSException raise:@"typecheck" format:@"Expected three matrices"];
      [first appendTransform:second];
      [result setArray:[self matrixArrayFromTransform:first]];
      [_operandStack addObject:result];
    }
  else if ([token isEqualToString:@"scale"] && [_operandStack.lastObject isKindOfClass:[NSMutableArray class]])
    {
      NSMutableArray *result = [self pop];
      NSNumber *sy = [self popNumber], *sx = [self popNumber];
      [result setArray:@[sx, @0, @0, sy, @0, @0]];
      [_operandStack addObject:result];
    }
  else if ([token isEqualToString:@"scale"])
    {
      NSNumber *sy = [self popNumber], *sx = [self popNumber];
      [_graphicsState.transform scaleXBy:[sx doubleValue] yBy:[sy doubleValue]];
    }
  else if ([token isEqualToString:@"rotate"])
    {
      [_graphicsState.transform rotateByDegrees:[[self popNumber] doubleValue]];
    }
  else if ([token isEqualToString:@"currentmatrix"])
    {
      id matrix = [_operandStack count] > 0 ? [self pop] : nil;
      NSMutableArray *values = [self matrixArrayFromTransform:_graphicsState.transform];
      if ([matrix isKindOfClass:[NSMutableArray class]] && [matrix count] >= 6)
        {
          for (NSUInteger i = 0; i < 6; i++) matrix[i] = values[i];
          [_operandStack addObject:matrix];
        }
      else
        {
          [_operandStack addObject:values];
        }
    }
  else if ([token isEqualToString:@"setmatrix"])
    {
      NSAffineTransform *matrix = [self transformFromMatrixObject:[self pop]];
      if (matrix != nil) _graphicsState.transform = matrix;
    }
  else if ([token isEqualToString:@"initmatrix"])
    {
      _graphicsState.transform = [NSAffineTransform transform];
    }
  else if ([token isEqualToString:@"matrix"])
    {
      [_operandStack addObject:[NSMutableArray arrayWithObjects:@1, @0, @0, @1, @0, @0, nil]];
    }
  else if ([token isEqualToString:@"identmatrix"])
    {
      id matrix = [_operandStack count] > 0 ? [self pop] : nil;
      NSMutableArray *identity = [NSMutableArray arrayWithObjects:@1, @0, @0, @1, @0, @0, nil];
      if ([matrix isKindOfClass:[NSMutableArray class]] && [matrix count] >= 6)
        {
          for (NSUInteger i = 0; i < 6; i++) matrix[i] = identity[i];
          [_operandStack addObject:matrix];
        }
      else
        {
          [_operandStack addObject:identity];
        }
    }
  else if ([token isEqualToString:@"defaultmatrix"])
    {
      id matrix = [_operandStack count] > 0 ? [self pop] : nil;
      NSMutableArray *identity = [NSMutableArray arrayWithObjects:@1, @0, @0, @1, @0, @0, nil];
      if ([matrix isKindOfClass:[NSMutableArray class]] && [matrix count] >= 6)
        {
          for (NSUInteger i = 0; i < 6; i++) matrix[i] = identity[i];
          [_operandStack addObject:matrix];
        }
      else
        {
          [_operandStack addObject:identity];
        }
    }
  else if ([token isEqualToString:@"definefont"])
    {
      NSDictionary *font = [self pop];
      NSString *name = [self keyForName:[self pop]];
      if ([font[@"FontType"] integerValue] != 3 || ![font[@"BuildChar"] isKindOfClass:[PSProcedure class]])
        [NSException raise:@"invalidfont" format:@"Expected Type 3 font with BuildChar"];
      if (!_resources[@"Font"]) _resources[@"Font"] = [NSMutableDictionary dictionary];
      _resources[@"Font"][name] = font;
      [_operandStack addObject:font];
    }
  else if ([token isEqualToString:@"makefont"])
    {
      NSAffineTransform *scale = [self transformFromMatrixObject:[self pop]];
      NSMutableDictionary *font = [[self pop] mutableCopy];
      NSAffineTransform *matrix = [self transformFromMatrixObject:font[@"FontMatrix"]];
      if (!matrix || !scale) [NSException raise:@"invalidfont" format:@"Missing font matrix"];
      [matrix appendTransform:scale];
      font[@"FontMatrix"] = [self matrixArrayFromTransform:matrix];
      [_operandStack addObject:font];
    }
  else if ([token isEqualToString:@"setcachedevice"])
    {
      for (int i = 0; i < 4; i++) [self popNumber];
      CGFloat y = [[self popNumber] doubleValue], x = [[self popNumber] doubleValue];
      _glyphAdvance = [self transformDistanceX:x y:y];
    }
  else if ([token isEqualToString:@"selectfont"])
    {
      CGFloat size = [[self popNumber] doubleValue];
      _graphicsState.type3Font = nil;
      _graphicsState.font = [self fontFromObject:[self pop] size:size];
    }
  else if ([token isEqualToString:@"findfont"])
    {
      id fontName = [self pop];
      [_operandStack addObject:_resources[@"Font"][[self keyForName:fontName]] ?: [self fontFromObject:fontName size:12.0]];
    }
  else if ([token isEqualToString:@"scalefont"])
    {
      CGFloat size = [[self popNumber] doubleValue];
      id font = [self pop];
      [_operandStack addObject:[self fontFromObject:font size:size]];
    }
  else if ([token isEqualToString:@"setfont"])
    {
      id font = [self pop];
      _graphicsState.type3Font = [font isKindOfClass:[NSDictionary class]] ? font : nil;
      if (_graphicsState.type3Font) return;
      if ([font isKindOfClass:[NSFont class]]) _graphicsState.font = font;
      else _graphicsState.font = [self fontFromObject:font size:12.0];
    }
  else if ([token isEqualToString:@"currentfont"])
    {
      [_operandStack addObject:_graphicsState.type3Font ?: _graphicsState.font];
    }
  else if ([token isEqualToString:@"stringwidth"])
    {
      NSString *text = [self popString];
      NSSize size = [text sizeWithAttributes:@{NSFontAttributeName: _graphicsState.font}];
      [_operandStack addObjectsFromArray:@[@(size.width), @0]];
    }
  else if ([token isEqualToString:@"show"])
    {
      [self requireCurrentPoint];
      NSString *text = [self popString];
      if (_graphicsState.type3Font)
        {
          [self showType3String:text];
          return;
        }
      NSFont *font = _graphicsState.font ?: [NSFont systemFontOfSize:12];
      PSRenderOperation *operation = [[PSRenderOperation alloc] init];
      operation.type = @"show";
      operation.text = text;
      operation.point = _graphicsState.currentPoint;
      operation.font = font;
      operation.strokeColor = _graphicsState.strokeColor;
      operation.previousClips = _graphicsState.previousClips;
      operation.clipPath = [_graphicsState.clipPath copy];
      operation.transform = [_graphicsState.transform copy];
      [_pendingOperations addObject:operation];
      NSSize size = [text sizeWithAttributes:@{ NSFontAttributeName: font }];
      NSPoint advance = [self transformDistanceX:size.width y:0.0];
      _graphicsState.currentPoint = NSMakePoint(_graphicsState.currentPoint.x + advance.x,
                                                _graphicsState.currentPoint.y + advance.y);
      [_graphicsState.path moveToPoint:_graphicsState.currentPoint];
    }
  else if ([token isEqualToString:@"currentfile"])
    [_operandStack addObject:_input];
  else if ([token isEqualToString:@"filter"])
    {
      NSString *name = [self keyForName:[self pop]];
      id input = [self pop];
      if ([input isKindOfClass:[NSDictionary class]] && ![input count]) input = [self pop];
      PSImageSource *source = nil;
      if (input == _input && ([name isEqualToString:@"ASCIIHexDecode"] || [name isEqualToString:@"ASCII85Decode"]))
        {
          source = [PSImageSource new];
          source.file = _input;
          source.ascii85 = [name isEqualToString:@"ASCII85Decode"];
        }
      else if ([input isKindOfClass:[PSImageSource class]] && ![input compression] &&
               ([name isEqualToString:@"FlateDecode"] || [name isEqualToString:@"DCTDecode"]))
        {
          source = input;
          source.compression = name;
        }
      else [NSException raise:@"undefined" format:@"Unsupported filter or source for %@", name];
      [_operandStack addObject:source];
    }
  else if ([token isEqualToString:@"readline"])
    {
      NSString *buffer = [self popString];
      if ([self pop] != _input) [NSException raise:@"typecheck" format:@"Expected currentfile"];
      BOOL complete;
      NSString *line = [_input readLineWithLimit:buffer.length complete:&complete];
      [_operandStack addObjectsFromArray:@[line, @(complete)]];
    }
  else if ([token isEqualToString:@"readhexstring"])
    {
      id buffer = [self pop];
      id file = [self pop];
      if (file != _input || ![buffer respondsToSelector:@selector(length)])
        [NSException raise:@"typecheck" format:@"Expected currentfile and string"];
      NSData *data = [_input readHexBytes:[buffer length]];
      [_operandStack addObjectsFromArray:@[data, @(data.length == [buffer length])]];
    }
  else if ([token isEqualToString:@"image"] || [token isEqualToString:@"imagemask"] ||
           [token isEqualToString:@"imagegray"] || [token isEqualToString:@"colorimage"])
    {
      [self paintImage:token];
    }
  else if ([token isEqualToString:@"showpage"])
    {
      [_pages addObject:@{@"rect": [NSValue valueWithRect:_pageRect],
                          @"operations": _pendingOperations}];
      self.pendingOperations = [NSMutableArray array];
      self.graphicsState = [[PSGraphicsState alloc] init];
      [_renderView setNeedsDisplay:YES];
    }
  else if ([token isEqualToString:@"erasepage"])
    {
      [_pendingOperations removeAllObjects];
    }
  else
    {
      [NSException raise:@"undefined" format:@"Unknown operator or name '%@'", token];
    }
}
@end

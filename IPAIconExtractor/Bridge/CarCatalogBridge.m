#import "CarCatalogBridge.h"

#import <CoreGraphics/CoreGraphics.h>
#import <ImageIO/ImageIO.h>
#import <dlfcn.h>

// Dynamic declarations: none of these classes are linked directly.

@protocol IPACUICatalog <NSObject>
- (NSArray<NSString *> *)allImageNames;
- (NSArray *)imagesWithName:(NSString *)name;
- (void)enumerateNamedLookupsUsingBlock:(void (^)(id lookup))block;
@end

@protocol IPACUINamedLookup <NSObject>
- (NSString *)name;
- (NSString *)appearance;
- (id)_rendition;
- (id)key;
@end

@protocol IPACUINamedImage <NSObject>
- (CGImageRef)image CF_RETURNS_NOT_RETAINED;
@end

@protocol IPACUIThemeRendition <NSObject>
- (CGImageRef)unslicedImage CF_RETURNS_NOT_RETAINED;
- (CGImageRef)uncroppedImage CF_RETURNS_NOT_RETAINED;
@end

@protocol IPACUIRenditionKey <NSObject>
- (long long)themeIdiom;
- (long long)themeSubtype;
- (long long)themeAppearance;
- (long long)themeScale;
- (long long)themeDisplayGamut;
@end

// Lets us call CUICatalog's initializer on a class obtained from NSClassFromString
// without emitting a link-time reference to the private CoreUI framework.
@interface NSObject (IPACarCatalogInitializer)
- (instancetype)initWithURL:(NSURL *)url error:(NSError **)error;
@end

@interface IPACarIcon ()
@property (nonatomic, copy, readwrite) NSString *name;
@property (nonatomic, copy, readwrite) NSString *appearance;
@property (nonatomic, assign, readwrite) NSInteger appearanceIdentifier;
@property (nonatomic, assign, readwrite) NSInteger idiom;
@property (nonatomic, assign, readwrite) NSInteger subtype;
@property (nonatomic, assign, readwrite) NSInteger displayGamut;
@property (nonatomic, assign, readwrite) NSInteger scale;
@property (nonatomic, assign, readwrite) NSInteger pixelWidth;
@property (nonatomic, assign, readwrite) NSInteger pixelHeight;
@property (nonatomic, strong, readwrite) NSData *pngData;
@end

@implementation IPACarIcon
@end

static NSString *const IPACarCatalogErrorDomain = @"IPACarCatalogErrorDomain";
static const NSInteger IPAMinimumIconDimension = 60;
static const NSInteger IPAMaximumIconDimension = 16384;

static NSError *IPAMakeError(NSInteger code, NSString *description) {
    return [NSError errorWithDomain:IPACarCatalogErrorDomain
                               code:code
                           userInfo:@{NSLocalizedDescriptionKey: description}];
}

static NSData * _Nullable IPAPNGDataFromImage(CGImageRef image) {
    NSMutableData *data = [NSMutableData data];
    CGImageDestinationRef destination = CGImageDestinationCreateWithData(
        (__bridge CFMutableDataRef)data,
        CFSTR("public.png"),
        1,
        NULL
    );
    if (!destination) { return nil; }
    CGImageDestinationAddImage(destination, image, NULL);
    BOOL finished = CGImageDestinationFinalize(destination);
    CFRelease(destination);
    return finished ? [data copy] : nil;
}

static BOOL IPAIncludeName(NSString * _Nullable name,
                           NSSet<NSString *> *exactNames,
                           NSSet<NSString *> *lowercaseNames) {
    if (name.length == 0) { return NO; }
    if ([exactNames containsObject:name]) { return YES; }
    NSString *lowercase = name.lowercaseString;
    if ([lowercaseNames containsObject:lowercase]) { return YES; }
    return [lowercase hasPrefix:@"appicon"];
}

static Class _Nullable IPACatalogClass(void) {
    Class catalogClass = NSClassFromString(@"CUICatalog");
    if (catalogClass) { return catalogClass; }

    dlopen("/System/Library/PrivateFrameworks/CoreUI.framework/CoreUI", RTLD_NOW);
    return NSClassFromString(@"CUICatalog");
}

static CGImageRef _Nullable IPACreateImageForLookup(id lookup) {
    // This deliberately returns an unretained image: the lookup or rendition owns it,
    // and the caller only uses it while `lookup` is alive.
    if ([lookup respondsToSelector:@selector(_rendition)]) {
        id rendition = [(id<IPACUINamedLookup>)lookup _rendition];
        if ([rendition respondsToSelector:@selector(unslicedImage)]) {
            CGImageRef image = [(id<IPACUIThemeRendition>)rendition unslicedImage];
            if (image) { return image; }
        }
        if ([rendition respondsToSelector:@selector(uncroppedImage)]) {
            CGImageRef image = [(id<IPACUIThemeRendition>)rendition uncroppedImage];
            if (image) { return image; }
        }
    }
    if ([lookup respondsToSelector:@selector(image)]) {
        return [(id<IPACUINamedImage>)lookup image];
    }
    return NULL;
}

@implementation IPACarCatalog

+ (nullable NSArray<IPACarIcon *> *)iconImagesFromCatalogAtURL:(NSURL *)url
                                                     iconNames:(NSSet<NSString *> *)iconNames
                                                         error:(NSError * _Nullable * _Nullable)error {
    Class catalogClass = IPACatalogClass();
    if (!catalogClass) {
        if (error) {
            *error = IPAMakeError(1, @"CoreUI's CUICatalog class is unavailable on this system.");
        }
        return nil;
    }

    NSError *initError = nil;
    id<IPACUICatalog> catalog = nil;
    @try {
        catalog = [[catalogClass alloc] initWithURL:url error:&initError];
    } @catch (NSException *exception) {
        if (error) {
            *error = IPAMakeError(2, [NSString stringWithFormat:@"CUICatalog failed to open the catalog: %@", exception.reason ?: @"unknown error"]);
        }
        return nil;
    }
    if (!catalog) {
        if (error) {
            *error = initError ?: IPAMakeError(3, @"CUICatalog returned no catalog for this file.");
        }
        return nil;
    }

    NSMutableArray<IPACarIcon *> *results = [NSMutableArray array];
    NSSet<NSString *> *lowercaseNames = [NSSet setWithArray:[iconNames.allObjects valueForKey:@"lowercaseString"]];

    void (^consider)(id, NSString * _Nullable) = ^(id lookup, NSString * _Nullable fallbackName) {
        @try {
            if (![lookup respondsToSelector:@selector(name)]) { return; }
            NSString *lookupName = [(id<IPACUINamedLookup>)lookup name];
            NSString *name = lookupName.length > 0 ? lookupName : fallbackName;
            if (!IPAIncludeName(name, iconNames, lowercaseNames)) { return; }

            CGImageRef image = IPACreateImageForLookup(lookup);
            if (!image) { return; }
            size_t width = CGImageGetWidth(image);
            size_t height = CGImageGetHeight(image);
            if (width < (size_t)IPAMinimumIconDimension || height < (size_t)IPAMinimumIconDimension) { return; }
            if (width > (size_t)IPAMaximumIconDimension || height > (size_t)IPAMaximumIconDimension) { return; }

            NSData *pngData = IPAPNGDataFromImage(image);
            if (pngData.length == 0) { return; }

            NSString *appearance = @"";
            if ([lookup respondsToSelector:@selector(appearance)]) {
                id value = [(id<IPACUINamedLookup>)lookup appearance];
                if ([value isKindOfClass:[NSString class]]) { appearance = value; }
            }

            NSInteger appearanceIdentifier = 0;
            NSInteger idiom = 0;
            NSInteger subtype = 0;
            NSInteger displayGamut = 0;
            NSInteger scale = 0;
            if ([lookup respondsToSelector:@selector(key)]) {
                id key = [(id<IPACUINamedLookup>)lookup key];
                if ([key respondsToSelector:@selector(themeAppearance)]) {
                    appearanceIdentifier = (NSInteger)[(id<IPACUIRenditionKey>)key themeAppearance];
                }
                if ([key respondsToSelector:@selector(themeIdiom)]) {
                    idiom = (NSInteger)[(id<IPACUIRenditionKey>)key themeIdiom];
                }
                if ([key respondsToSelector:@selector(themeSubtype)]) {
                    subtype = (NSInteger)[(id<IPACUIRenditionKey>)key themeSubtype];
                }
                if ([key respondsToSelector:@selector(themeDisplayGamut)]) {
                    displayGamut = (NSInteger)[(id<IPACUIRenditionKey>)key themeDisplayGamut];
                }
                if ([key respondsToSelector:@selector(themeScale)]) {
                    scale = (NSInteger)[(id<IPACUIRenditionKey>)key themeScale];
                }
            }

            IPACarIcon *icon = [[IPACarIcon alloc] init];
            icon.name = name;
            icon.appearance = appearance;
            icon.appearanceIdentifier = appearanceIdentifier;
            icon.idiom = idiom;
            icon.subtype = subtype;
            icon.displayGamut = displayGamut;
            icon.scale = scale;
            icon.pixelWidth = (NSInteger)width;
            icon.pixelHeight = (NSInteger)height;
            icon.pngData = pngData;
            [results addObject:icon];
        } @catch (NSException *exception) {
            // A single malformed rendition must not abort extraction of the rest.
        }
    };

    @try {
        if ([catalog respondsToSelector:@selector(enumerateNamedLookupsUsingBlock:)]) {
            [catalog enumerateNamedLookupsUsingBlock:^(id lookup) {
                consider(lookup, nil);
            }];
        } else {
            for (NSString *name in [catalog allImageNames]) {
                if (!IPAIncludeName(name, iconNames, lowercaseNames)) { continue; }
                for (id image in [catalog imagesWithName:name]) {
                    consider(image, name);
                }
            }
        }
    } @catch (NSException *exception) {
        if (results.count == 0) {
            if (error) {
                *error = IPAMakeError(4, [NSString stringWithFormat:@"CoreUI failed while reading icons: %@", exception.reason ?: @"unknown error"]);
            }
            return nil;
        }
    }

    return [results copy];
}

@end

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// One PNG-encoded app-icon rendition found in an Assets.car catalog.
@interface IPACarIcon : NSObject
@property (nonatomic, copy, readonly) NSString *name;
@property (nonatomic, copy, readonly) NSString *appearance;
@property (nonatomic, assign, readonly) NSInteger appearanceIdentifier;
@property (nonatomic, assign, readonly) NSInteger idiom;
@property (nonatomic, assign, readonly) NSInteger subtype;
@property (nonatomic, assign, readonly) NSInteger displayGamut;
@property (nonatomic, assign, readonly) NSInteger scale;
@property (nonatomic, assign, readonly) NSInteger pixelWidth;
@property (nonatomic, assign, readonly) NSInteger pixelHeight;
@property (nonatomic, strong, readonly) NSData *pngData;
@end

/// Reads app-icon renditions from a compiled Assets.car catalog using CoreUI.
/// CoreUI is loaded dynamically so the project does not link a private framework.
@interface IPACarCatalog : NSObject

+ (nullable NSArray<IPACarIcon *> *)iconImagesFromCatalogAtURL:(NSURL *)url
                                                     iconNames:(NSSet<NSString *> *)iconNames
                                                         error:(NSError * _Nullable * _Nullable)error
    NS_SWIFT_NAME(iconImages(fromCatalogAt:iconNames:));

@end

NS_ASSUME_NONNULL_END

#pragma once
#import <Foundation/Foundation.h>

BOOL MWValidIPv4(NSString *value);

// A connection has exactly three local settings. Authentication belongs to OpenSSH.
@interface MWEndpoint : NSObject
@property(nonatomic, readonly, copy) NSString *user;
@property(nonatomic, readonly, copy) NSString *source;
@property(nonatomic, readonly, copy) NSString *address;
@property(nonatomic, readonly) NSArray<NSString *> *sshArguments;
- (NSString *)unlockBindingForDiagnostics:(NSData *)diagnostics;
+ (NSURL *)settingsURL;
+ (instancetype)readFromURL:(NSURL *)url;
- (instancetype)initWithUser:(NSString *)user source:(NSString *)source address:(NSString *)address;
- (instancetype)init NS_UNAVAILABLE;
- (BOOL)writeToURL:(NSURL *)url error:(NSError **)error;
@end

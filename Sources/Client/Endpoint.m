#import "Endpoint.h"
#import <CommonCrypto/CommonDigest.h>
#include <arpa/inet.h>

static BOOL validAddress(NSString *value) {
    if (![value isKindOfClass:NSString.class] || value.length > 15)
        return NO;
    struct in_addr ip;
    char canonical[INET_ADDRSTRLEN];
    if (inet_pton(AF_INET, value.UTF8String, &ip) != 1 || !inet_ntop(AF_INET, &ip, canonical, sizeof canonical))
        return NO;
    // Compare the complete NSString, including any embedded NUL or trailing text.
    uint32_t first = ntohl(ip.s_addr) >> 24;
    return first > 0 && first != 127 && first < 224 && [value isEqualToString:@(canonical)];
}

@implementation MWEndpoint
+ (NSURL *)settingsURL {
    NSURL *base = [NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory
                                                       inDomains:NSUserDomainMask]
                      .firstObject;
    return [base URLByAppendingPathComponent:@"MacWeave/Endpoint.plist"];
}

+ (instancetype)readFromURL:(NSURL *)url {
    NSDictionary *d = [NSDictionary dictionaryWithContentsOfURL:url error:nil];
    return [[self alloc] initWithUser:d[@"User"] source:d[@"Source"] address:d[@"Address"]];
}

- (instancetype)initWithUser:(NSString *)user source:(NSString *)source address:(NSString *)address {
    if (![user isKindOfClass:NSString.class] || user.length > 64 ||
        ![[NSPredicate predicateWithFormat:@"SELF MATCHES %@", @"[a-zA-Z0-9_][a-zA-Z0-9_-]{0,63}"]
            evaluateWithObject:user] ||
        !validAddress(source) || !validAddress(address) || [source isEqual:address])
        return nil;
    if ((self = [super init])) {
        _user = [user copy];
        _source = [source copy];
        _address = [address copy];
    }
    return self;
}

- (BOOL)writeToURL:(NSURL *)url error:(NSError **)error {
    if (![NSFileManager.defaultManager createDirectoryAtURL:url.URLByDeletingLastPathComponent
                                withIntermediateDirectories:YES
                                                 attributes:@{NSFilePosixPermissions : @0700}
                                                      error:error])
        return NO;
    NSDictionary *values = @{@"User" : self.user, @"Address" : self.address, @"Source" : self.source};
    return [values writeToURL:url error:error];
}

// This is an extra binding on top of OpenSSH's mandatory host verification.
// Accept only the local verification trace available at the first handshake.
// Unsupported OpenSSH versions or ambiguous diagnostics leave manual input intact.
- (NSString *)unlockBindingForDiagnostics:(NSData *)diagnostics {
    if (!diagnostics.length || diagnostics.length > 16384)
        return nil;
    NSString *text = [[NSString alloc] initWithData:diagnostics encoding:NSUTF8StringEncoding];
    if (!text || [text componentsSeparatedByString:@"Server host key:"].count != 2)
        return nil;
    NSString *pattern = @"\\Adebug1: sshconnect\\.c:verify_host_key\\(\\):[0-9]+ "
                        @"\\(bin=/usr/bin/ssh, pid=[0-9]+\\): Server host key: "
                        @"([A-Za-z0-9@._+-]+ SHA256:[A-Za-z0-9+/]{43})\\r?\\n";
    NSRegularExpression *trace = [NSRegularExpression regularExpressionWithPattern:pattern
        options:0 error:nil];
    NSTextCheckingResult *match = [trace firstMatchInString:text options:0 range:NSMakeRange(0, text.length)];
    if (!match)
        return nil;
    NSString *key = [text substringWithRange:[match rangeAtIndex:1]];
    NSString *tuple = [@[ self.source, self.user, self.address, key ] componentsJoinedByString:@"\n"];
    NSData *bytes = [tuple dataUsingEncoding:NSUTF8StringEncoding];
    unsigned char hash[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(bytes.bytes, (CC_LONG)bytes.length, hash);
    return [[NSData dataWithBytes:hash length:sizeof(hash)] base64EncodedStringWithOptions:0];
}

- (NSArray<NSString *> *)sshArguments {
    // Only the fixed host command is parsed by a remote shell. Never interpolate endpoint values into it.
    return @[
        @"-T",
        @"-b",
        self.source,
        @"-o",
        @"BatchMode=yes",
        @"-o",
        @"StrictHostKeyChecking=yes",
        @"-o",
        @"VerifyHostKeyDNS=no",
        @"-o",
        @"FingerprintHash=sha256",
        @"-o",
        @"LogVerbose=sshconnect.c:verify_host_key():*",
        @"-o",
        @"ClearAllForwardings=yes",
        @"-o",
        @"ForwardAgent=no",
        @"-o",
        @"ForwardX11=no",
        @"-o",
        @"PermitLocalCommand=no",
        @"-o",
        @"ProxyCommand=none",
        @"-o",
        @"ControlMaster=no",
        @"-o",
        @"ControlPath=none",
        @"-o",
        @"ConnectTimeout=6",
        @"-o",
        @"ServerAliveInterval=3",
        @"-o",
        @"ServerAliveCountMax=2",
        [NSString stringWithFormat:@"%@@%@", self.user, self.address],
        @"exec \"$HOME/Applications/MacWeave Host.app/Contents/MacOS/MacWeaveHost\" --bridge"
    ];
}
@end

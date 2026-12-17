#pragma once
#import <Foundation/Foundation.h>

BOOL validSessionToken(NSString *token);
int sessionChannel(NSString *token, BOOL output);
int claimSession(void);
int relay(void);

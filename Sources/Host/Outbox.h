#pragma once
#import <Foundation/Foundation.h>

// Implemented in main.m: the single queue that writes packets to the SSH channel.
BOOL sendPacket(NSData *packet);
BOOL congested(void);
BOOL sendLoginVideo(NSData *packet, BOOL (^valid)(void));
void notifyClient(NSDictionary *msg);

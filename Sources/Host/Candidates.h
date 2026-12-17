#pragma once
#import <Foundation/Foundation.h>

void candidatesAfterKey(pid_t pid, unsigned parent);
void stopCandidates(void);
NSString *chooseCandidate(NSDictionary *command, pid_t pid, unsigned parent);

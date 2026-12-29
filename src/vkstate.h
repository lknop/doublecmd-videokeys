/* What the tests read with VKGetState(), which both plugins export. Double Commander
 * does not use it. */
#ifndef VKSTATE_H
#define VKSTATE_H

typedef struct {
    double position; /* seconds, where the player really is */
    double duration; /* 0 while it is not known */
    double rate;     /* 0 while paused */
    double volume;   /* 0 ... 1 */
    int muted;
    int failed; /* the file cannot be played */
} VKState;

#endif

#ifndef STAGE_SDL_H
#define STAGE_SDL_H
#include <SDL3/SDL.h>
// Normalize the SDL union for Swift without depending on its imported layout.
typedef struct {
    int kind; // 1 button, 2 added, 3 removed
    SDL_JoystickID device;
    int button;
    bool down;
    Uint64 timestamp;
} StageInputEvent;
static inline bool StagePollInput(StageInputEvent *out) {
    SDL_Event e;
    while (SDL_PollEvent(&e)) {
        if (e.type == SDL_EVENT_JOYSTICK_BUTTON_DOWN || e.type == SDL_EVENT_JOYSTICK_BUTTON_UP) {
            *out = (StageInputEvent){1, e.jbutton.which, e.jbutton.button, e.jbutton.down, e.jbutton.timestamp};
            return true;
        }
        if (e.type == SDL_EVENT_JOYSTICK_ADDED || e.type == SDL_EVENT_JOYSTICK_REMOVED) {
            *out = (StageInputEvent){e.type == SDL_EVENT_JOYSTICK_ADDED ? 2 : 3, e.jdevice.which, 0, false, e.jdevice.timestamp};
            return true;
        }
    }
    return false;
}
#endif

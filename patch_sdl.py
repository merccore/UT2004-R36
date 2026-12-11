#!/usr/bin/env python3
"""R36H KMSDRM/GLES startup fix for SDL3 3.4.16 (compatible with 3.2.10).

v8 keeps only the functional part of the old diagnostic patch: when the
ES3 EGL load fails, unload the partially-initialised EGL library before the
ES2 retry, and report both errors if the retry also fails. The v7 per-call
MAKECURRENT/SWAP/UNLOAD logging is gone (it fired on the frame hot path).
"""
from pathlib import Path

ROOT = Path('/opt/src/SDL/src/video')
kms = ROOT / 'kmsdrm/SDL_kmsdrmvideo.c'

if not kms.is_file():
    raise SystemExit(f'PATCH FAILED: SDL source file not found: {kms}')

s = kms.read_text(encoding='utf-8')
platform_macro = 'EGL_PLATFORM_GBM_KHR' if 'EGL_PLATFORM_GBM_KHR' in s else 'EGL_PLATFORM_GBM_MESA'
old = '''            if (!SDL_EGL_LoadLibrary(_this, NULL, egl_display, EGL_PLATFORM_GBM_MESA)) {
                // Try again with OpenGL ES 2.0
                _this->gl_config.profile_mask = SDL_GL_CONTEXT_PROFILE_ES;
                _this->gl_config.major_version = 2;
                _this->gl_config.minor_version = 0;
                if (!SDL_EGL_LoadLibrary(_this, NULL, egl_display, EGL_PLATFORM_GBM_MESA)) {
                    return SDL_SetError("Can't load EGL/GL library on window creation.");
                }
            }
'''
new = '''            if (!SDL_EGL_LoadLibrary(_this, NULL, egl_display, EGL_PLATFORM_GBM_MESA)) {
                char first_egl_error[512];
                SDL_strlcpy(first_egl_error, SDL_GetError(), sizeof(first_egl_error));
                SDL_LogError(SDL_LOG_CATEGORY_VIDEO,
                             "KMSDRM: EGL/GLES ES3 initialization failed: %s",
                             first_egl_error);
                /* A failed EGL init may leave partially allocated EGL state. */
                SDL_EGL_UnloadLibrary(_this);
                // Try again with OpenGL ES 2.0
                _this->gl_config.profile_mask = SDL_GL_CONTEXT_PROFILE_ES;
                _this->gl_config.major_version = 2;
                _this->gl_config.minor_version = 0;
                if (!SDL_EGL_LoadLibrary(_this, NULL, egl_display, EGL_PLATFORM_GBM_MESA)) {
                    char second_egl_error[512];
                    SDL_strlcpy(second_egl_error, SDL_GetError(), sizeof(second_egl_error));
                    SDL_LogError(SDL_LOG_CATEGORY_VIDEO,
                                 "KMSDRM: EGL/GLES ES2 retry failed: %s",
                                 second_egl_error);
                    SDL_EGL_UnloadLibrary(_this);
                    return SDL_SetError("Can't load EGL/GL library on window creation (ES3: %s; ES2: %s)",
                                        first_egl_error, second_egl_error);
                }
            }
'''
old = old.replace('EGL_PLATFORM_GBM_MESA', platform_macro)
new = new.replace('EGL_PLATFORM_GBM_MESA', platform_macro)
if old in s:
    s = s.replace(old, new, 1)
elif 'EGL/GLES ES3 initialization failed' not in s:
    raise SystemExit('PATCH FAILED: SDL KMSDRM EGL fallback block not found')
kms.write_text(s, encoding='utf-8', newline='\n')
print('SDL3 R36H patch applied: ES3/ES2 EGL fallback cleanup (no hot-path logging).')

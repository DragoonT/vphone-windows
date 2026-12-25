#pragma once
#include <winsock2.h>
#include <windows.h>
#undef ERROR_SUCCESS_
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include <time.h>
char *strsep(char **s, const char *d); char *realpath(const char *p, char *o);
static inline FILE *funopen(const void *c, void *r, void *w, void *s, void *cl) { return NULL; }
#ifndef VPHONE_HAVE_CLOCK_GETTIME_NSEC_NP
#define VPHONE_HAVE_CLOCK_GETTIME_NSEC_NP 1
static inline uint64_t clock_gettime_nsec_np(int c) { struct timespec t; clock_gettime(c, &t); return t.tv_sec * 1000000000ULL + t.tv_nsec; }
#endif

#pragma once
#include <winsock2.h>
#define poll(a,b,c) WSAPoll(a,b,c)

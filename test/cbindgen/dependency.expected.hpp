#pragma once

#include <cstdarg>
#include <cstdint>
#include <cstdlib>
#include <ostream>
#include <new>

struct Payload {
  uint32_t value;
};

struct Message {
  Payload payload;
};

extern "C" {

void consume(const Message *message);

}  // extern "C"

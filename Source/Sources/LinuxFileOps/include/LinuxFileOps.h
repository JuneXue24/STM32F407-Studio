#pragma once

// Return zero on success or a positive errno. Caller owns both temporary paths.
int studio_replace_staged(const char *staging, const char *destination);

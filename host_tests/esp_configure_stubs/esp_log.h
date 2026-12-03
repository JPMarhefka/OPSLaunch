#ifndef OPSLAUNCH_TEST_ESP_LOG_H
#define OPSLAUNCH_TEST_ESP_LOG_H

#include <stdio.h>

#define ESP_LOGI(...) do { if (0) (void)fprintf(stderr, __VA_ARGS__); } while (0)
#define ESP_LOGW(...) do { if (0) (void)fprintf(stderr, __VA_ARGS__); } while (0)
#define ESP_LOG_BUFFER_HEX_LEVEL(tag, data, length, level) \
    do { (void)(tag); (void)(data); (void)(length); (void)(level); } while (0)

#define ESP_LOG_INFO 0
#define ESP_LOG_WARN 1

#endif

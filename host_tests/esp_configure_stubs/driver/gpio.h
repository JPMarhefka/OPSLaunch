#ifndef OPSLAUNCH_TEST_GPIO_H
#define OPSLAUNCH_TEST_GPIO_H

#include "esp_err.h"

typedef int gpio_num_t;

#define GPIO_NUM_NC (-1)
#define GPIO_MODE_OUTPUT_OD 1

esp_err_t gpio_set_level(gpio_num_t gpio_num, unsigned int level);
esp_err_t gpio_set_direction(gpio_num_t gpio_num, int mode);

#endif

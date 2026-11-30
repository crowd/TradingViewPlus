TARGET := iphone:clang:latest:17.0
ARCHS = arm64
THEOS_PACKAGE_SCHEME = rootless
INSTALL_TARGET_PROCESSES = tradingView

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = TradingViewPlus
TradingViewPlus_FILES = Sources/TradingViewPlus.m
TradingViewPlus_CFLAGS = -fobjc-arc -Wall -Wextra -Werror
TradingViewPlus_FRAMEWORKS = Foundation UIKit WebKit
TradingViewPlus_LDFLAGS = -L$(ELLEKIT_LIB_DIR) -lellekit

include $(THEOS_MAKE_PATH)/tweak.mk

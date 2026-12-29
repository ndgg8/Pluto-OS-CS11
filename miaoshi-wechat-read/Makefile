TARGET := iphone:clang:latest:15.0
ARCHS = arm64 arm64e
THEOS_PACKAGE_SCHEME = rootless
INSTALL_TARGET_PROCESSES = WeChat

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = MiaoshiWeChatRead
MiaoshiWeChatRead_FILES = Tweak.xm
MiaoshiWeChatRead_CFLAGS = -fobjc-arc
MiaoshiWeChatRead_FRAMEWORKS = UIKit Foundation

include $(THEOS_MAKE_PATH)/tweak.mk

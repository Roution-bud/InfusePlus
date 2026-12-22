TARGET := iphone:clang:latest:16.0
ARCHS = arm64
INSTALL_TARGET_PROCESSES = Infuse

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = InfuseRotate

InfuseRotate_FILES = Tweak.x
InfuseRotate_CFLAGS = -fobjc-arc
InfuseRotate_FRAMEWORKS = UIKit

include $(THEOS_MAKE_PATH)/tweak.mk

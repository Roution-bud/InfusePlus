TARGET := iphone:clang:latest:16.0
ARCHS = arm64
INSTALL_TARGET_PROCESSES = Infuse

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = InfuseRotate

InfuseRotate_FILES = Tweak.x
InfuseRotate_CFLAGS = -fobjc-arc
InfuseRotate_FRAMEWORKS = UIKit
# %hook 을 ObjC 런타임으로 생성 → CydiaSubstrate/ElleKit 없이 단독 동작
InfuseRotate_LOGOS_DEFAULT_GENERATOR = internal

include $(THEOS_MAKE_PATH)/tweak.mk

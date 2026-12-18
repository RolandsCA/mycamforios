TARGET := iphone:clang:latest:16.0
ARCHS = arm64
INSTALL_TARGET_PROCESSES = com.dazz.hoop com.guppir.swiprForFriends com.makesuperdream.3fun

THEOS_PACKAGE_SCHEME = rootless

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = RolCAMSpoof
RolCAMSpoof_FILES = Tweak.xm
RolCAMSpoof_FRAMEWORKS = UIKit AVFoundation

include $(THEOS_MAKE_PATH)/tweak.mk

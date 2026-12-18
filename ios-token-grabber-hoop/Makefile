TARGET := iphone:clang:latest:16.0
ARCHS = arm64
INSTALL_TARGET_PROCESSES = com.dazz.hoop

# Dopamine is a rootless jailbreak: the tweak has to be installed into
# /var/jb, not into /. Without this the package lands in the rootful
# location and is never injected.
THEOS_PACKAGE_SCHEME = rootless

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = HoopTokenGrab

HoopTokenGrab_FILES = Tweak.xm
HoopTokenGrab_FRAMEWORKS = UIKit

include $(THEOS_MAKE_PATH)/tweak.mk

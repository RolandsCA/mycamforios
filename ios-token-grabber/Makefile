TARGET := iphone:clang:latest:16.0
ARCHS = arm64 arm64e
INSTALL_TARGET_PROCESSES = com.guppir.swiprForFriends

# Dopamine is a rootless jailbreak: the tweak has to be installed into
# /var/jb, not into /, and link with @rpath. Without this the package lands
# in the rootful location and is never injected.
THEOS_PACKAGE_SCHEME = rootless

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = BefriendTokenGrab

BefriendTokenGrab_FILES = Tweak.xm

include $(THEOS_MAKE_PATH)/tweak.mk

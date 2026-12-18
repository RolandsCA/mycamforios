TARGET := iphone:clang:latest:16.0
ARCHS = arm64
INSTALL_TARGET_PROCESSES = RolCAM

THEOS_PACKAGE_SCHEME = rootless

include $(THEOS)/makefiles/common.mk

APPLICATION_NAME = RolCAM

RolCAM_FILES = main.m AppDelegate.m RootViewController.m
RolCAM_FRAMEWORKS = UIKit
RolCAM_CODESIGN_FLAGS = -Sentitlements.plist

include $(THEOS_MAKE_PATH)/application.mk

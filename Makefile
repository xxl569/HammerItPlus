TARGET := iphone:clang:latest:14.0
INSTALL_TARGET_PROCESSES = SpringBoard Preferences

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = HammerItPlus

HammerItPlus_FILES = Tweak.x HIPlusPrefs.m HIPlusOpenAIClient.m
HammerItPlus_CFLAGS = -fobjc-arc -Wno-deprecated-declarations
HammerItPlus_FRAMEWORKS = UIKit Foundation NaturalLanguage QuartzCore
HammerItPlus_PRIVATE_FRAMEWORKS = Preferences

SUBPROJECTS += HammerItPlusPrefs

include $(THEOS_MAKE_PATH)/tweak.mk
include $(THEOS_MAKE_PATH)/aggregate.mk

internal-stage::
	$(ECHO_NOTHING)mkdir -p $(THEOS_STAGING_DIR)$(THEOS_PACKAGE_INSTALL_PREFIX)/Library/libSandy$(ECHO_END)
	$(ECHO_NOTHING)cp resources/HammerItPlus.libSandy.plist $(THEOS_STAGING_DIR)$(THEOS_PACKAGE_INSTALL_PREFIX)/Library/libSandy/HammerItPlus.plist$(ECHO_END)

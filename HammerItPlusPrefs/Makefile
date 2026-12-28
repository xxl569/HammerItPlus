TARGET := iphone:clang:latest:14.0

include $(THEOS)/makefiles/common.mk

BUNDLE_NAME = HammerItPlusPrefs

HammerItPlusPrefs_FILES = HIPlusRootListController.m ../HIPlusPrefs.m ../HIPlusOpenAIClient.m
HammerItPlusPrefs_FRAMEWORKS = UIKit Foundation
HammerItPlusPrefs_PRIVATE_FRAMEWORKS = Preferences
HammerItPlusPrefs_INSTALL_PATH = /Library/PreferenceBundles
HammerItPlusPrefs_CFLAGS = -fobjc-arc -Wno-deprecated-declarations -I..

include $(THEOS_MAKE_PATH)/bundle.mk

internal-stage::
	$(ECHO_NOTHING)mkdir -p $(THEOS_STAGING_DIR)$(THEOS_PACKAGE_INSTALL_PREFIX)/Library/PreferenceLoader/Preferences$(ECHO_END)
	$(ECHO_NOTHING)cp entry.plist $(THEOS_STAGING_DIR)$(THEOS_PACKAGE_INSTALL_PREFIX)/Library/PreferenceLoader/Preferences/HammerItPlusPrefs.plist$(ECHO_END)

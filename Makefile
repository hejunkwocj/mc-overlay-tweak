TARGET = iphone:clang:latest:13.0
ARCHS = arm64

TWEAK_NAME = MCImport
MCImport_FILES = Tweak.x
MCImport_CFLAGS = -fobjc-arc
MCImport_LDFLAGS = -lz

include $(THEOS)/makefiles/common.mk
include $(THEOS_MAKE_PATH)/tweak.mk

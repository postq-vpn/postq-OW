include $(TOPDIR)/rules.mk

PKG_NAME:=luci-app-postq

PKG_VERSION := $(if $(POSTQ_VERSION),$(POSTQ_VERSION),0.$(shell date +%d%m%Y))

PKG_RELEASE:=1

LUCI_TITLE:=LuCI PostQ VPN app
LUCI_DEPENDS:=+luci-base +postq
LUCI_PKGARCH:=all
LUCI_LANG.ru:=Русский (Russian)
LUCI_LANG.en:=English

PKG_LICENSE:=GPL-2.0-or-later
PKG_MAINTAINER:=ITDog <podkop@itdog.info>

LUCI_LANGUAGES:=en ru

# luci.mk only defines its own postinst when none is set, so the default LuCI cache
# cleanup is repeated here, followed by removal of the view directories of earlier
# versions: opkg does not delete files that disappeared from a package, and every
# release installs a new view/postq_<hash>/ (see cache-bust.sh). The directory
# the menu entry points to is the installed one and is kept.
define Package/$(PKG_NAME)/postinst
[ -n "$${IPKG_INSTROOT}" ] || {
	rm -f /tmp/luci-indexcache.*
	rm -rf /tmp/luci-modulecache/
	killall -HUP rpcd 2>/dev/null
	view_dir="$${LUCI_VIEW_DIR:-/www/luci-static/resources/view}"
	menu_file="$${LUCI_MENU_FILE:-/usr/share/luci/menu.d/luci-app-postq.json}"
	active="$$(sed -n 's#.*"path": *"\(postq_[0-9a-f]*\)/postq".*#\1#p' "$$menu_file" 2>/dev/null | head -n 1)"
	if [ -n "$$active" ] && [ -d "$$view_dir/$$active" ]; then
		for dir in "$$view_dir"/postq_* "$$view_dir"/postq; do
			[ -d "$$dir" ] || continue
			[ "$$dir" = "$$view_dir/$$active" ] && continue
			rm -rf "$$dir"
		done
	fi
	exit 0
}
endef

include $(TOPDIR)/feeds/luci/luci.mk

define Package/$(PKG_NAME)/install
	$(INSTALL_DIR) $(1)$(HTDOCS)
	$(CP) $(PKG_BUILD_DIR)/htdocs/* $(1)$(HTDOCS)/
	$(INSTALL_DIR) $(1)/
	$(CP) $(PKG_BUILD_DIR)/root/* $(1)/
	$(INSTALL_BIN) $(PKG_BUILD_DIR)/root/usr/bin/postq-read $(1)/usr/bin/postq-read
	sed -i -e 's/__COMPILED_VERSION_VARIABLE__/$(PKG_VERSION)/g' $(1)$(HTDOCS)/luci-static/resources/view/postq/main.js || true
	# No comments and indentation on the router's flash: luci.mk minifies in the
	# install this package replaces (see minify.sh). Before the cache busting,
	# so the tag is taken from what is installed.
	PATH="$(STAGING_DIR_HOSTPKG)/bin:$(STAGING_DIR_HOST)/bin:$(PATH)" sh "$(CURDIR)/minify.sh" "$(1)$(HTDOCS)"
	# Content-hashed view directory + rewritten requires/menu path, so a browser
	# cannot keep serving the previous version's JS after an update
	# (see cache-bust.sh). Must run after the version stamp above.
	sh "$(CURDIR)/cache-bust.sh" "$(1)$(HTDOCS)" "$(1)"
endef

$(eval $(call BuildPackage,$(PKG_NAME)))
# syntax=docker/dockerfile:1
#
# Rootless Docker-in-Docker с пользователем "agent".
#
#   * собственный dockerd, работающий в rootless-режиме от непривилегированного
#     пользователя "agent" (uid 1000, без root и без sudo);
#   * собственный unix-сокет /srv/dind/docker.sock — сокет хостового docker
#     в контейнер НЕ монтируется, демоны полностью изолированы;
#   * внутренние контейнеры можно запускать от непривилегированного пользователя.
#
# Собран по официальному рецепту docker:dind-rootless (заменено только имя
# пользователя: rootless -> agent):
# https://github.com/docker-library/docker/blob/master/Dockerfile-dind-rootless.template
#
FROM docker:29-dind

# Утилиты для rootless-режима:
#   iproute2       - "ip" для rootlesskit (версии из busybox недостаточно);
#   slirp4netns    - сетевой драйвер rootlesskit;
#   fuse-overlayfs - overlayfs для rootless (нужен на ядрах < 5.11).
# (newuidmap/newgidmap из shadow-uidmap и iptables уже есть в docker:dind)
RUN apk add --no-cache iproute2 slirp4netns fuse-overlayfs

# "/run/user/UID" используется по умолчанию как XDG_RUNTIME_DIR
RUN mkdir -p /run/user && chmod 1777 /run/user

# Непривилегированный пользователь "agent" с диапазонами subuid/subgid,
# необходимыми для rootless dockerd (позволяют внутренним контейнерам
# работать под любыми uid/gid, в том числе 1000).
RUN set -eux; \
	adduser -h /home/agent -g 'Agent' -D -u 1000 agent; \
	echo 'agent:100000:65536' >> /etc/subuid; \
	echo 'agent:100000:65536' >> /etc/subgid

# rootlesskit из официального набора docker-rootless-extras
# (версия закреплена, контрольная сумма проверяется)
RUN set -eux; \
	apkArch="$(apk --print-arch)"; \
	case "$apkArch" in \
		x86_64) \
			url='https://download.docker.com/linux/static/stable/x86_64/docker-rootless-extras-29.10.2.tgz'; \
			sha256='6d5c1ca19b94d47a7fe07af0156fb1a228728880d2a45baaa013afa39bf2d200'; \
			;; \
		aarch64) \
			url='https://download.docker.com/linux/static/stable/aarch64/docker-rootless-extras-29.10.2.tgz'; \
			sha256='9cdadfde2a77c27308ed06d0b610e9ddaf8b21449cb38f99f674020de91fc932'; \
			;; \
		*) echo >&2 "error: unsupported architecture ($apkArch)"; exit 1 ;; \
	esac; \
	wget -O rootless.tgz "$url"; \
	echo "$sha256 *rootless.tgz" | sha256sum -c -; \
	tar --extract \
		--file rootless.tgz \
		--strip-components 1 \
		--directory /usr/local/bin/ \
		'docker-rootless-extras/rootlesskit' \
	; \
	rm rootless.tgz; \
	rootlesskit --version

# Предсоздаём каталог данных демона и каталог сокета, чтобы именованные
# volumes при первом монтировании унаследовали владельца "agent".
RUN set -eux; \
	mkdir -p /home/agent/.local/share/docker /srv/dind; \
	chown -R agent:agent /home/agent /srv/dind

# docker CLI внутри контейнера сразу обращается к внутреннему демону
ENV XDG_RUNTIME_DIR=/run/user/1000 \
	DOCKER_HOST=unix:///srv/dind/docker.sock

VOLUME /home/agent/.local/share/docker

# Весь контейнер работает от непривилегированного пользователя:
# ни root, ни sudo внутри нет.
USER agent
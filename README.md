# Rootless Docker-in-Docker (пользователь `agent`)

Контейнер, внутри которого работает **rootless Docker Engine**:

- собственный демон `dockerd`, запущенный **от непривилегированного пользователя
  `agent`** (uid 1000) — root и sudo внутри контейнера отсутствуют;
- собственный unix-сокет **`/srv/dind/docker.sock`** — сокет хостового docker
  (`/var/run/docker.sock`) в контейнер **не монтируется**, поэтому внутренний
  демон полностью изолирован от docker на хосте (ни сокета, ни `/var/lib/docker`,
  ни процессов);
- внутренние контейнеры запускаются от пользователя `agent` без root-прав
  (команда `--user`, пример ниже);
- хранилище внутреннего демона — именованный volume `dind-data`, а не диск хоста.

Образ собран по официальному рецепту [`docker:dind-rootless`](https://hub.docker.com/_/docker)
(отличие — имя пользователя `agent` вместо `rootless`).

## Структура

```
rootless-dind/
├── Dockerfile          # образ: docker:29-dind + rootlesskit + пользователь agent
├── docker-compose.yml  # запуск контейнера
└── README.md
```

## Требования к хосту

- Linux + Docker Engine 20.10+ (рекомендуется cgroup v2);
- ядру разрешены непривилегированные user namespaces:

  ```bash
  cat /proc/sys/kernel/unprivileged_userns_clone   # должно быть 1 (Debian/Ubuntu)
  sysctl user.max_user_namespaces                  # должно быть > 0
  ```

- Ubuntu 24.04+ на хосте: если `rootlesskit` жалуется на создание namespaces,
  выполните `sudo sysctl kernel.apparmor_restrict_unprivileged_userns=0`.

## Быстрый старт

```bash
docker compose up -d --build

# демон живой?
docker compose exec dind-rootless docker info

# внутренний сокет
docker compose exec dind-rootless ls -l /srv/dind/docker.sock

# кто работает внутри контейнера — только agent, никакого root/sudo
docker compose exec dind-rootless id
docker compose exec dind-rootless which sudo   # пусто
```

То же самое без compose:

```bash
docker build -t rootless-dind:agent .
docker run -d --name rootless-dind --privileged \
  -v dind-data:/home/agent/.local/share/docker \
  -v dind-socket:/srv/dind \
  rootless-dind:agent dockerd --host=unix:///srv/dind/docker.sock
```

## Запуск внутренних контейнеров от `agent` (без root)

```bash
# числовой uid работает в любом образе:
docker compose exec dind-rootless \
  docker run --rm --user 1000:1000 alpine:latest id
# uid=1000 gid=1000

# или заведите пользователя agent в своём образе:
cat <<'EOF' > Dockerfile
FROM alpine:latest
RUN adduser -D agent
USER agent
CMD ["sleep", "infinity"]
EOF
docker compose exec -T dind-rootless docker build -t my-agent-image .
docker compose exec dind-rootless \
  docker run --rm --user agent my-agent-image id
```

Важно: в rootless-режиме даже `root` внутри внутреннего контейнера
**не является root на хосте** — его uid отображается в subuid-диапазон
пользователя `agent` (100000–165535). Флаг `--user` дополнительно гарантирует,
что процесс вообще не будет root-ом.

Диапазоны subuid/subgid настроены в образе, поэтому любой uid/gid внутри
внутренних контейнеров работает (за это отвечает setuid-хелпер `newuidmap`
из `shadow-uidmap` — штатный механизм rootless docker).

## Доступ к внутреннему демону из другого контейнера

Сокет лежит в volume `dind-socket` — смонтируйте его и укажите `DOCKER_HOST`:

```bash
docker run --rm \
  -v rootless-dind_dind-socket:/srv/dind \
  -e DOCKER_HOST=unix:///srv/dind/docker.sock \
  docker:29-cli docker ps
```

(имя volume = `<имя-проекта-compose>_dind-socket`).

## Проверка изоляции от хостового docker

```bash
# на хосте внутренние контейнеры не видны:
docker ps                      # пусто (или только хостовые контейнеры)

# внутри контейнера нет сокета хоста:
docker compose exec dind-rootless ls -l /var/run/docker.sock
# "No such file or directory"

# у внутреннего демона свой data-root и свой socket:
docker compose exec dind-rootless docker info --format '{{.DockerRootDir}}'
# /home/agent/.local/share/docker
```

## Безопасность

- В образе нет пользователя root в рантайме: контейнер стартует и работает
  от `agent` (uid 1000), `sudo` не установлен.
- `--privileged` во внешнем контейнере нужен только для того, чтобы ядро
  разрешило создание user/mount/net namespaces внутри. Демон и внутренние
  контейнеры работают строго внутри namespaces rootlesskit и subuid-отображения.
  Учтите общее ограничение: privileged-контейнер по определению имеет широкие
  возможности относительно ядра хоста — если нужна жёсткая изоляция,
  используйте VM.
- Ограничения ресурсов (`--memory`, `--cpus`) для внутренних контейнеров
  требуют делегирования cgroup пользователю `agent`; без делегания они просто
  не будут действовать (демон стартует с предупреждением).

## Устранение неполадок

| Симптом | Решение |
|---|---|
| `failed to mount overlay: operation not supported` (ядро < 5.11) | в образе уже есть `fuse-overlayfs`; при необходимости явно: `command: ["dockerd", "--storage-driver=fuse-overlayfs", "--host=unix:///srv/dind/docker.sock"]` |
| ошибки `iptables`/`nf_tables` при старте внутренних контейнеров | проверьте на хосте, что загружены модули `nf_tables` (или `ip_tables`), либо запустите демон с `--iptables=false` |
| медленная сеть / проблемы MTU | `-e DOCKERD_ROOTLESS_ROOTLESSKIT_MTU=65520` |
| `permission denied` при создании namespaces на Ubuntu 24.04+ хосте | `sudo sysctl kernel.apparmor_restrict_unprivileged_userns=0` |
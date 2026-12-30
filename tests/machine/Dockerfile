# The machine the tests connect to: a small Linux with an SSH server, rsync,
# git and bash, as a real one would have, and nothing else of the library's. Its
# one user, builder, logs in with the key given in AUTHORIZED_KEY. It stops
# by itself after an hour, should the tests that started it be killed.
# BASE: another registry's, when Docker Hub refuses it.
ARG BASE=alpine:3
FROM ${BASE}
RUN apk add --no-cache openssh-server rsync git bash \
  && adduser -D -s /bin/sh builder \
  && echo 'builder:*' | chpasswd -e
CMD ["sh", "-c", "mkdir -p -m 700 /home/builder/.ssh && echo \"$AUTHORIZED_KEY\" >/home/builder/.ssh/authorized_keys && chown -R builder:builder /home/builder/.ssh && ssh-keygen -A >/dev/null && exec timeout 3600 /usr/sbin/sshd -D -e"]

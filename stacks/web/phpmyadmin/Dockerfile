# =============================================================================
# phpMyAdmin officiel (image Apache).
# Docs : https://docs.phpmyadmin.net/
#        https://github.com/phpmyadmin/docker
# =============================================================================
FROM phpmyadmin:5.2.3

# Derrière Traefik : journaliser l'IP réelle du client (X-Forwarded-For).
# 172.16.0.0/12 = réseaux Docker IPv4 ; fd00::/8 = adresses IPv6 locales
# (ULA, RFC 4193) des réseaux Docker, jamais routées sur Internet.
RUN a2enmod remoteip \
    && printf 'RemoteIPHeader X-Forwarded-For\nRemoteIPTrustedProxy 172.16.0.0/12\nRemoteIPTrustedProxy fd00::/8\n' \
        > /etc/apache2/conf-enabled/remoteip.conf

LABEL org.opencontainers.image.title="phpMyAdmin"

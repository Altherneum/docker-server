# =============================================================================
# Site de memes statique.
# Docs : https://httpd.apache.org/docs/2.4/
# =============================================================================
FROM httpd:2.4.69-alpine3.24

# Derrière Traefik : journaliser l'IP réelle du client (X-Forwarded-For).
# 172.16.0.0/12 = réseaux Docker IPv4 ; fd00::/8 = adresses IPv6 locales
# (ULA, RFC 4193) des réseaux Docker, jamais routées sur Internet.
RUN printf '\nLoadModule remoteip_module modules/mod_remoteip.so\nRemoteIPHeader X-Forwarded-For\nRemoteIPTrustedProxy 172.16.0.0/12\nRemoteIPTrustedProxy fd00::/8\n' >> /usr/local/apache2/conf/httpd.conf

COPY public/ /usr/local/apache2/htdocs/

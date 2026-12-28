# =============================================================================
# Site PHP + MariaDB.
# Base commune : images/php-apache (Alpine + Apache + PHP par défaut Alpine).
# Le code du site est cloné dans ./src (voir make php-site-src) et monté
# dans /var/www/html. La racine web est ./src/public.
# =============================================================================
FROM php-apache:latest

# git est requis par /api/deploy pour mettre à jour le dépôt monté.
RUN apk add --no-cache git

COPY apache.conf /etc/apache2/conf.d/10-php-site.conf
COPY entrypoint.sh /usr/local/bin/php-site-entrypoint
COPY db-ready.php /usr/local/bin/php-site-db-ready
COPY init-db.php /usr/local/bin/php-site-init-db
COPY crontab /etc/crontabs/apache

RUN chmod +x /usr/local/bin/php-site-entrypoint \
    && chmod 0644 /usr/local/bin/php-site-db-ready /usr/local/bin/php-site-init-db \
    && chmod 0600 /etc/crontabs/apache

ENTRYPOINT ["/usr/local/bin/php-site-entrypoint"]
CMD ["httpd", "-DFOREGROUND"]

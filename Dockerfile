# syntax=docker/dockerfile:1.4

#############################
# Composer Stage – install PHP dependencies
#############################
FROM composer:2 AS composer
WORKDIR /app
COPY composer.json composer.lock ./
RUN composer install --no-dev --optimize-autoloader  # production-ready autoloader


#############################
# Final Stage – runtime image
#############################
FROM ghcr.io/linuxserver/baseimage-alpine-nginx:3.22
# See: https://github.com/linuxserver/docker-baseimage-alpine-nginx/blob/3.22/Dockerfile
# All PHP pre-requisites are already handled

LABEL by=error311
ENV UPLOAD_MAX_FILESIZE=5G POST_MAX_SIZE=5G TOTAL_UPLOAD_SIZE=5G \
  PERSISTENT_TOKENS_KEY=default_please_change_this_key \
  PUID=99 PGID=100

# Copy config, code, and vendor
COPY custom-php.ini /defaults/user.ini
COPY . /app/www
COPY --from=composer /app/vendor /app/www/vendor

RUN echo "**** configure php ****" && \
  sed -i "s#;error_log = log/php84/error.log.*#error_log = /config/log/php/error.log#g" \
  /etc/php84/php-fpm.conf && \
  sed -i "s#user = nobody.*#user = abc#g" \
  /etc/php84/php-fpm.d/www.conf && \
  sed -i "s#group = nobody.*#group = abc#g" \
  /etc/php84/php-fpm.d/www.conf



#########################################################################################################



# ── ensure config/ is writable by abc so sed -i can work ──
RUN mkdir -p /app/www/config \
  && chown -R abc:abc /app/www/config \
  && chmod 750 /app/www/config

# Secure permissions: code read-only, only data dirs writable
RUN chown -R root:abc /app/www && \
  find /app/www -type d -exec chmod 755 {} \; && \
  find /app/www -type f -exec chmod 644 {} \; && \
  mkdir -p /app/www/public/uploads /app/www/users /app/www/metadata && \
  chown -R abc:abc /app/www/public/uploads /app/www/users /app/www/metadata && \
  chmod -R 775 /app/www/public/uploads /app/www/users /app/www/metadata  # writable upload areas

# Apache site configuration
RUN cat <<'EOF' > /etc/apache2/sites-available/000-default.conf
<VirtualHost *:80>
    # Global settings
    TraceEnable off
    KeepAlive On
    MaxKeepAliveRequests 100
    KeepAliveTimeout 5
    Timeout 60

    ServerAdmin webmaster@localhost
    DocumentRoot /app/www/public

    # Security headers for all responses
    <IfModule mod_headers.c>
      Header always set X-Frame-Options "SAMEORIGIN"
      Header always set X-Content-Type-Options "nosniff"
      Header always set X-XSS-Protection "1; mode=block"
      Header always set Referrer-Policy "strict-origin-when-cross-origin"
      Header always set Content-Security-Policy "default-src 'self'; script-src 'self' https://cdnjs.cloudflare.com https://cdn.jsdelivr.net https://stackpath.bootstrapcdn.com; style-src 'self' 'unsafe-inline' https://fonts.googleapis.com https://cdnjs.cloudflare.com https://cdn.jsdelivr.net https://stackpath.bootstrapcdn.com; font-src 'self' https://fonts.gstatic.com; img-src 'self' data: blob:; connect-src 'self'; frame-src 'self'; frame-ancestors 'none'; base-uri 'self'; form-action 'self';"
    </IfModule>

    # Compression
    <IfModule mod_deflate.c>
      AddOutputFilterByType DEFLATE text/html text/plain text/css application/javascript application/json
    </IfModule>

    # Cache static assets
    <IfModule mod_expires.c>
      ExpiresActive on
      ExpiresByType image/jpeg      "access plus 1 month"
      ExpiresByType image/png       "access plus 1 month"
      ExpiresByType text/css        "access plus 1 week"
      ExpiresByType application/javascript "access plus 3 hour"
    </IfModule>

    # Protect uploads directory
    Alias /uploads/ /app/www/uploads/
    <Directory "/app/www/uploads/">
        Options -Indexes
        AllowOverride None
        <IfModule mod_php7.c>
           php_flag engine off
        </IfModule>
        <IfModule mod_php.c>
           php_flag engine off
        </IfModule>
        Require all granted
    </Directory>

    # Public directory
    <Directory "/app/www/public">
        AllowOverride All
        Require all granted
        DirectoryIndex index.html index.php
    </Directory>

    # Deny access to hidden files
    <FilesMatch "^\.">
      Require all denied
    </FilesMatch>
    
    <Files "api.php">
    Header always set Content-Security-Policy "default-src 'self'; script-src 'self' https://cdn.redoc.ly; style-src 'self' 'unsafe-inline'; worker-src 'self' https://cdn.redoc.ly blob:; connect-src 'self'; img-src 'self' data: blob:; frame-ancestors 'self'; base-uri 'self'; form-action 'self';"
    </Files>

    ErrorLog /app/www/metadata/log/error.log
    CustomLog /app/www/metadata/log/access.log combined
</VirtualHost>
EOF

# Enable required modules
RUN a2enmod rewrite headers proxy proxy_fcgi expires deflate ssl

EXPOSE 80 443
COPY start.sh /usr/local/bin/start.sh
RUN chmod +x /usr/local/bin/start.sh

CMD ["/usr/local/bin/start.sh"]
# Files for deployed backend

The following files can be created under the deployed machine's home directory.

# Steps for deployment:

After building the backend image to github container repository, do the following:

## 1. Updating the machine IP to be reachable via Netlify's DNS

1. In netlify, grab an access token from User Settings > Applications > Personal Access Tokens
2. Inside the deployed machine, run `sudo apt install -y jq curl dnsutils` to install tools to update Netlify's DNS record automatically
3. Create the env file with your access token:

```
sudo apt install -y jq curl dnsutils
mkdir -p ~/bin ~/.config/netlify-ddns
nano ~/.config/netlify-ddns/env
```

Edit the file:

```
NETLIFY_TOKEN="replace-this-with-your-token"
DOMAIN="henkimaailma.net"
SUBDOMAIN="home"
TTL=300
```

Save your changes and lock down the file to only be readable by the backend's local user.

```
chmod 600 ~/.config/netlify-ddns/env
```

4. Create script to auto-update the Netlify DDNS record via Netlify's API, using your access token stored securely in the env file.

```
nano ~bin/netlify-ddns.sh
```

```
#!/usr/bin/env bash
set -euo pipefail

# shellcheck source=/dev/null
source "$HOME/.config/netlify-ddns/env"

API="https://api.netlify.com/api/v1"
HOST="${SUBDOMAIN}.${DOMAIN}"
auth=(-H "Authorization: Bearer ${NETLIFY_TOKEN}" -H "Content-Type: application/json")

# 1. Current public IPv4
ip=$(curl -4 -fsS --max-time 10 https://api.ipify.org)
[[ $ip =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]] || { echo "Bad IP response: '$ip'" >&2; exit 1; }

# 2. Find the DNS zone and existing A records for the host
zone_id=$(curl -fsS "${auth[@]}" "$API/dns_zones" \
  | jq -r --arg d "$DOMAIN" '.[] | select(.name==$d) | .id')
[[ -n $zone_id ]] || { echo "DNS zone for $DOMAIN not found" >&2; exit 1; }

records=$(curl -fsS "${auth[@]}" "$API/dns_zones/$zone_id/dns_records")
current=$(jq -r --arg h "$HOST" \
  '[.[] | select(.type=="A" and .hostname==$h)] | .[0].value // empty' <<<"$records")

# 3. Nothing to do if unchanged
[[ $current == "$ip" ]] && exit 0

old_ids=$(jq -r --arg h "$HOST" \
  '.[] | select(.type=="A" and .hostname==$h) | .id' <<<"$records")

# 4. Create the new record first, then remove the old ones
body=$(jq -n --arg h "$HOST" --arg v "$ip" --argjson t "$TTL" \
  '{type:"A", hostname:$h, value:$v, ttl:$t}')
curl -fsS -X POST "${auth[@]}" -d "$body" \
  "$API/dns_zones/$zone_id/dns_records" >/dev/null

for id in $old_ids; do
  curl -fsS -X DELETE "${auth[@]}" "$API/dns_zones/$zone_id/dns_records/$id" >/dev/null
done

echo "$(date -Is) $HOST: ${current:-none} -> $ip"
```

Save the script, set it to be executable by this user and run the script.

```
chmod 700 ~/bin/netlify-ddns.sh
~/bin/netlify-ddns.sh
```

Then create a cronjob that runs the script periodically to update the DNS record.

```
crontab -e
```

Add line:

```
*/5 * * * * $HOME/bin/netlify-ddns.sh >> $HOME/netlify-ddns.log 2>&1
```

## 2. Configure the firewall for the deployed machine

1. Install ufw

```
sudo apt install -y ufw
```

Create rules to disallow everything incoming, allow everything outgoing, allow SSH from home network, allow HTTP and HTTPS and start ufw.

```
sudo ufw default deny incoming
sudo ufw default allow outgoing
sudo ufw allow from 192.168.101.0/24 to any port 22 proto tcp
sudo ufw allow from fe80::/10 to any port 22 proto tcp
sudo ufw allow 80/tcp
sudo ufw allow 443/tcp
sudo ufw enable
sudo ufw status verbose 
```

## 3. Creating the reverse proxy forthe deployed machine

The deployment uses Caddy as a reverse proxy as Caddy automatically deals with the web certificate handshakes. 

SSH into the machine, create a docker network and a folder for the proxy files:

```
docker network create vaapukka-proxy
mkdir -p ~/vaapukka-server/proxy && cd ~/vaapukka-server/proxy
nano compose.yml
```

Add to the compose file:

```
services:
  caddy:
    image: caddy:2
    restart: unless-stopped
    ports:
      - "80:80"
      - "443:443"
    volumes:
      - ./Caddyfile:/etc/caddy/Caddyfile:ro
      - caddy_data:/data
      - caddy_config:/config
    networks: [vaapukka-proxy]

volumes:
  caddy_data:
  caddy_config:

networks:
  vaapukka-proxy:
    external: true
```

Create a Caddyfile and populate with subdomain definitions (add other things later after creating the initial definition for the web cert handshake):

```
nano Caddyfile
```

```
home.henkimaailma.net {
    respond "Hello, this is Vaapukka." 200
}
```

Start the proxy container so that Caddy can fetch the web cert.

```
cd ~/vaapukka-server/proxy
docker compose up -d
docker compose logs -f caddy
```

## 4. Pulling and starting the backend itself

Create folders for the backend and create a compose file for the backend:

```
cd ~/vaapukka-server && mkdir henkimaailma-be && cd henkimaailma-be
nano compose.yml
```

```
# compose.yml  
services:  
 henkimaailma-db:       
   image: postgres:16  
   restart: unless-stopped  
   environment:  
     POSTGRES_USER: ${DB_USER}  
     POSTGRES_PASSWORD: ${DB_PASSWORD}  
     POSTGRES_DB: ${DB_NAME}  
   volumes:  
     - pgdata:/var/lib/postgresql/data  
   networks: [henkimaailma-backend-network]  
  
 henkimaailma-web:  
   image: ghcr.io/henrikahkonen/henkimaailma-django-be:latest  
   restart: unless-stopped      
   depends_on: [henkimaailma-db]  
   env_file: .env  
   environment:     
     DB_HOST: henkimaailma-db  
   networks: [henkimaailma-backend-network, vaapukka-proxy]  
  
volumes:    
 pgdata:  
  
networks:    
 henkimaailma-backend-network:  
 vaapukka-proxy:  
   external: true
```

Add your env variables:

```
nano env
```

```
DJANGO_SECRET_KEY="a_secure_key_generated_by_django_in_python_google_if_need_to_know_how"
DB_SSL_REQUIRE=False
DEBUG_MODE=True
BACKUPS_ENABLED=False

DB_NAME=your_database_name
DB_USER=your_db_username
DB_PORT=5432
DB_PASSWORD=your_password
```

Pull the backend image (will take some minutes!) and start the container:

```
docker compose pull
docker compose up -d
```

Add to the proxy's Caddyfile the backend:

```
cd ~/vaapukka-server/proxy/
nano Caddyfile
```

```
home.henkimaailma.net {
    respond "Hello, this is Vaapukka." 200
}

api.henkimaailma.net {
    reverse_proxy henkimaailma-web:8000
}
```

Try to connect to the backend and check logs:

```
docker compose logs -f henkimaailma-web
```

## 5. Run the django migrations:

```
docker compose exec web python manage.py migrate
```

## 6. Create backups

Create a folder for the db backups and make it accessable by only the current deployed machine user:

```
mkdir ~/backups && chmod 700 ~/backups
```


Create a script that makes a backup of the postgresql database and make it executable:

```
nano ~/bin/db-backup.sh
```

```
#!/usr/bin/env bash
set -euo pipefail
cd ~/homeserver/henkimaailma
out=~/backups/henkimaailma_$(date +%F).dump
docker compose exec -T henkimaailma-db sh -c 'pg_dump -U "$POSTGRES_USER" -Fc "$POSTGRES_DB"' > "$out"
chmod 600 "$out"
find ~/backups -name 'henkimaailma_*.dump' -mtime +14 -delete
```

```
chmod 700 ~/bin/db-backup.sh
```

Add nightly backup cronjob:

```
crontab -e
```
Add line:
```
30 3 * * * $HOME/bin/db-backup.sh
```

# agent-bootstrap: openclaw on {{SERVER_NAME}} (port 80, no SSL yet)
# Per-agent override of remote/nginx/agent.conf.tpl: the OpenClaw gateway
# requires proxy client attribution — the proxy must overwrite (not just
# append to) X-Forwarded-For, and gateway.trustedProxies must trust the
# loopback proxy. Without this the gateway answers 403 to proxied API calls.
server {
    listen 80;
    server_name {{SERVER_NAME}};

    location / {
        proxy_pass http://127.0.0.1:{{AGENT_PORT}};
        proxy_http_version 1.1;
        proxy_set_header Upgrade $http_upgrade;
        proxy_set_header Connection "upgrade";
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $remote_addr;
        proxy_set_header X-Forwarded-Proto $scheme;
    }
}

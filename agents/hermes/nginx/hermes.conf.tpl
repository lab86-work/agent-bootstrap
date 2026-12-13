# agent-bootstrap: hermes on {{SERVER_NAME}} (port 80, no SSL yet)
# Per-agent override of remote/nginx/agent.conf.tpl: the Hermes dashboard
# rejects unknown Host headers ("Invalid Host header. Dashboard requests
# must use the bound hostname..."), so the proxy rewrites Host to the
# loopback bind address instead of forwarding {{SERVER_NAME}}.
server {
    listen 80;
    server_name {{SERVER_NAME}};

    location / {
        proxy_pass http://127.0.0.1:{{AGENT_PORT}};
        proxy_http_version 1.1;
        proxy_set_header Upgrade $http_upgrade;
        proxy_set_header Connection "upgrade";
        proxy_set_header Host 127.0.0.1;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
    }
}

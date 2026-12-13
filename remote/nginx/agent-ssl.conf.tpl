# agent-bootstrap SSL variant generated from the plain template.
# Internal self-signed certificate (sudo script): .lan names cannot use public CAs.
# agent-bootstrap: {{AGENT_NAME}} on {{SERVER_NAME}} (port 80 redirect to 443 ssl)
server {
    listen 80;
    server_name {{SERVER_NAME}};
    return 301 https://$host$request_uri;
}

server {
    listen 443 ssl http2;
    server_name {{SERVER_NAME}};
    ssl_certificate /etc/nginx/ssl/agent-bootstrap-{{AGENT_NAME}}.crt;
    ssl_certificate_key /etc/nginx/ssl/agent-bootstrap-{{AGENT_NAME}}.key;
    ssl_protocols TLSv1.2 TLSv1.3;

    location / {
        proxy_pass http://127.0.0.1:{{AGENT_PORT}};
        proxy_http_version 1.1;
        proxy_set_header Upgrade $http_upgrade;
        proxy_set_header Connection "upgrade";
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
    }
}

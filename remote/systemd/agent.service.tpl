[Unit]
Description={{AGENT_NAME}} agent (agent-bootstrap)
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
ExecStart={{SERVICE_CMD}}
EnvironmentFile=%h/.config/{{AGENT_NAME}}/{{AGENT_NAME}}.env
Restart=on-failure
RestartSec=5

[Install]
WantedBy=default.target

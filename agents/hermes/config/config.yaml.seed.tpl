# Hermes configuration — rendered by agent-bootstrap at deploy/update time.
# Model/provider come from MODEL_PROVIDER / MODEL_NAME. API keys never go
# in this file; they stay in ~/.hermes/.env (mode 600).
model:
  provider: "{{MODEL_PROVIDER}}"
  default: "{{MODEL_NAME}}"
  base_url: "{{MODEL_BASE_URL}}"

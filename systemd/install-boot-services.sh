#!/bin/sh
# Install and enable Qwen4 and Open WebUI as boot services.
set -e
repo=/home/bmidgley/ryzen32gb
chmod +x "$repo/systemd/wait-for-qwen4.sh"
install -m 644 "$repo/systemd/qwen4.service" /etc/systemd/system/qwen4.service
install -m 644 "$repo/systemd/open-webui.service" /etc/systemd/system/open-webui.service
systemctl daemon-reload
systemctl enable qwen4.service open-webui.service
echo "Installed qwen4.service and open-webui.service."
echo "Stop any manual servers on ports 8000 and 8080, then:"
echo "  systemctl start qwen4.service open-webui.service"

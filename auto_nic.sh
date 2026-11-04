#!/bin/bash
# 定义颜色变量
RED='\e[1;31m'
GREEN='\e[1;32m'
RESET='\e[0m'

# 获取带IPv4的网卡为公网网卡
PUBLIC_NIC=""
PUBLIC_IP=""
while read -r line; do
    nic=$(echo "$line" | awk '{print $2}')
    ipaddr=$(echo "$line" | grep -oP '(?<=inet\s)\d+(\.\d+){3}')
    if [[ -n "$ipaddr" && "$nic" != "lo" ]]; then
        PUBLIC_NIC="$nic"
        PUBLIC_IP="$ipaddr"
        break
    fi
done < <(ip -4 -o addr show)

if [ -z "$PUBLIC_IP" ]; then
    echo -e "${RED}错误：未找到公网IP配置（没有网卡配置IPv4地址）${RESET}"
    exit 1
fi
echo -e "${GREEN}识别公网网卡：$PUBLIC_NIC，公网IP：$PUBLIC_IP${RESET}"

INTERNAL_IP="100.${PUBLIC_IP#*.}"
echo -e "${GREEN}计划配置内网IP：$INTERNAL_IP${RESET}"

# 遍历网卡，排除公网网卡，找万兆网卡
echo -e "${GREEN}正在查找另一块万兆网卡...${RESET}"
TARGET_NIC=""
for NIC in $(ip -o link show | awk -F': ' '$2 != "lo" && $2 != "'"$PUBLIC_NIC"'" {print $2}'); do
    SPEED=$(ethtool "$NIC" 2>/dev/null | grep -i "Speed:" | awk '{print $2}')
    if [[ "$SPEED" == *"10000"* ]]; then
        TARGET_NIC="$NIC"
        break
    fi
done

if [ -z "$TARGET_NIC" ]; then
    echo -e "${RED}错误：未找到另一块万兆网卡！${RESET}"
    echo -e "${RED}提示：虚拟化网卡无法通过ethtool识别速率，如果是虚拟机，请注释速度判断，手动指定网卡${RESET}"
    exit 1
fi
echo -e "${GREEN}找到目标万兆网卡：$TARGET_NIC${RESET}"

CONFIG_FILE="/etc/sysconfig/network-scripts/ifcfg-$TARGET_NIC"
echo -e "${GREEN}正在写入配置 $CONFIG_FILE...${RESET}"
cat > "$CONFIG_FILE" <<EOF
DEVICE=$TARGET_NIC
BOOTPROTO=static
ONBOOT=yes
IPADDR=$INTERNAL_IP
NETMASK=255.255.255.0
EOF

# 优先判断 network 服务（CentOS7传统网络），不再优先nmcli
echo -e "${GREEN}重启 network 服务加载配置${RESET}"
systemctl restart network
if [ $? -ne 0 ]; then
    echo -e "${RED}network 服务重启失败，请检查网卡配置！${RESET}"
    exit 1
fi

# 校验IP是否生效
echo -e "\n${GREEN}===== 配置完成，校验网卡IP =====${RESET}"
CHECK_IP=$(ip -4 addr show "$TARGET_NIC" | grep -oP '(?<=inet\s)\d+(\.\d+){3}')
if [[ "$CHECK_IP" == "$INTERNAL_IP" ]]; then
    echo -e "${GREEN}✅ $TARGET_NIC IP地址生效：$CHECK_IP${RESET}"
else
    echo -e "${RED}❌ $TARGET_NIC IP配置未生效，当前识别IP：$CHECK_IP${RESET}"
    exit 1
fi

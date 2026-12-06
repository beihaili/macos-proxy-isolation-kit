// Clash Verge Rev 全局扩展脚本模板（四域隔离 + AI Fail-Closed + 换订阅自动继承）
//
// 使用方法：
//   1. 复制本文件为 Clash Verge 全局扩展脚本（通常位于：
//      ~/Library/Application Support/io.github.clash-verge-rev.clash-verge-rev/profiles/Script.js）
//   2. 按需修改下方「用户自定义配置区」中的企业域名、网关网段、自建直连服务器与远控进程名
//   3. 保持 verge.yaml 中 enable_dns_settings: false，避免覆盖订阅内置的 AI nameserver-policy
//   4. 使用 `node --check Script.js` 校验语法后重启 Clash Verge 生效

// ==================== 用户自定义配置区（按自己环境修改） ====================

// 1. 企业零信任 VPN（如 aTrust）虚拟网段与内网网段（排除出 TUN）
const CORP_CIDRS = [
  "10.0.0.0/8",
  "198.18.0.0/16", // aTrust 常见零信任虚拟地址池（本脚本将 Clash Fake-IP 错开到 198.19.0.1/16）
  "28.0.0.0/8",    // aTrust 历史/部分网关使用的隧道地址段
  "2.0.0.0/24",    // aTrust 部分网关使用的隧道接口段
];

// 2. 企业 VPN 门户公网 IP（建议按 /24 留余量，防止门户 IP 漂移导致登录页报网络错误）
//    提示：通过 `dig +short vpn.corp.example.com` 查询后替换为真实网段
const CORP_GATEWAYS = [
  // "203.0.113.0/24",
];

// 3. 企业内网与零信任相关域名（跳过 Fake-IP、跳过域名嗅探、置顶直连）
const CORP_DOMAINS = [
  "+.corp.example.com",
  "+.corp.internal",
  "+.sangfor.com.cn",
  "+.sangfor.com",
];

// 4. 自有业务服务器 / 不应走代理的公网 IP 与域名（防 SSH 或 API 回环进代理隧道）
const DIRECT_SERVER_CIDRS = [
  // "198.51.100.10/32",
];
const DIRECT_DOMAINS = [
  // "api.example.com",
];

// 5. 跨国远控软件进程名（置顶直连，降低延迟并避免占用代理流量）
const REMOTE_DESKTOP_PROCESSES = [
  "UURemote",
  "UURemoteS",
  "UURemoteDaemon",
  "UURemoteService",
];

// 6. 外部协作私网（如 ZeroTier）进程与网段（置顶直连，防 UDP 9993 打洞异常或混流）
const ZEROTIER_PROCESSES = ["zerotier-one", "ZeroTier"];
const ZEROTIER_SUBNETS = [
  // "10.244.0.0/16",
];

// 7. 可选：跨国远控目标机的固定公网 IP（按 no-resolve 精准直连，切勿用无 no-resolve 的 GEOIP 国家直连）
const FIXED_DIRECT_IPS = [
  // "198.51.100.25/32",
];

// 8. 严格 Fail-Closed 策略组（强制移除 DIRECT，末尾追加 REJECT，宁可断网绝不裸连）
const FAIL_CLOSED_SELECT_GROUPS = [
  "AI-人工智能",
  "GOOGLE-谷歌",
  "PROXY-代理",
  "PROXY",
];

// 9. Apple 系统联网探测域名（避免 macOS 误报无网络连接）
const APPLE_PROBE_DOMAINS = [
  "captive.apple.com",
  "+.captive.apple.com",
  "www.appleiphonecell.com",
  "www.airport.us",
  "www.ibook.info",
  "www.itools.info",
  "www.thinkdifferent.us",
  "netcts.cdn-apple.com",
];

// ==================== 核心编排逻辑（通常无需改动） ====================

function addUnique(arr, items) {
  const out = Array.isArray(arr) ? arr.slice() : [];
  for (const it of items) {
    if (it && !out.includes(it)) out.push(it);
  }
  return out;
}

function toDomainRules(domains) {
  const rules = [];
  for (const d of domains) {
    if (!d) continue;
    if (d.startsWith("+.")) {
      rules.push("DOMAIN-SUFFIX," + d.slice(2) + ",DIRECT");
    } else if (d.startsWith("*.")) {
      rules.push("DOMAIN-SUFFIX," + d.slice(2) + ",DIRECT");
    } else {
      rules.push("DOMAIN," + d + ",DIRECT");
    }
  }
  return rules;
}

function toCidrRules(cidrs) {
  return cidrs
    .filter(Boolean)
    .map((c) => "IP-CIDR," + (c.includes("/") ? c : c + "/32") + ",DIRECT,no-resolve");
}

function buildPrependRules() {
  return [
    ...toCidrRules(FIXED_DIRECT_IPS),
    ...toCidrRules(DIRECT_SERVER_CIDRS),
    ...DIRECT_DOMAINS.filter(Boolean).map((d) => "DOMAIN-SUFFIX," + d + ",DIRECT"),
    ...REMOTE_DESKTOP_PROCESSES.map((p) => "PROCESS-NAME," + p + ",DIRECT"),
    ...ZEROTIER_PROCESSES.map((p) => "PROCESS-NAME," + p + ",DIRECT"),
    ...toCidrRules(ZEROTIER_SUBNETS),
    ...toDomainRules(CORP_DOMAINS),
    ...toCidrRules(CORP_GATEWAYS),
    ...toCidrRules(CORP_CIDRS),
    ...toDomainRules(APPLE_PROBE_DOMAINS),
  ];
}

function main(config, profileName) {
  // 1. DNS 与 IPv6 隔离：Fake-IP 改用 198.19.0.1/16 避开 aTrust，显式仅监听 127.0.0.1:53
  config.ipv6 = false;
  config.dns = config.dns || {};
  config.dns["ipv6"] = false;
  config.dns["enable"] = true;
  config.dns["listen"] = "127.0.0.1:53";
  config.dns["enhanced-mode"] = "fake-ip";
  config.dns["fake-ip-range"] = "198.19.0.1/16";
  delete config.dns["fake-ip-range6"];
  config.dns["fake-ip-filter"] = addUnique(config.dns["fake-ip-filter"], [
    "*.lan",
    "+.local",
    ...CORP_DOMAINS,
    ...APPLE_PROBE_DOMAINS,
  ]);

  // 2. 全局运行模式与进程匹配（永远规则模式，防止全局模式放大单点抖动）
  config.mode = "rule";
  config["find-process-mode"] = "strict";

  // 3. TUN 配置：mixed 栈 + DNS 透明劫持 + 排除企业与自有服务器网段
  config.tun = config.tun || {};
  config.tun["stack"] = "mixed";
  config.tun["dns-hijack"] = addUnique(config.tun["dns-hijack"], [
    "any:53",
    "tcp://any:53",
  ]);
  config.tun["route-exclude-address"] = addUnique(
    config.tun["route-exclude-address"],
    [...CORP_CIDRS, ...CORP_GATEWAYS, ...DIRECT_SERVER_CIDRS]
  );

  // 4. 域名嗅探（跳过企业与 Apple 推送/探测域名）
  config.sniffer = {
    enable: true,
    "force-dns-mapping": true,
    "parse-pure-ip": true,
    "override-destination": true,
    sniff: {
      HTTP: { ports: [80, "8080-8880"], "override-destination": true },
      TLS: { ports: [443, 8443] },
      QUIC: { ports: [443, 8443] },
    },
    "skip-domain": addUnique(config.sniffer && config.sniffer["skip-domain"], [
      ...CORP_DOMAINS,
      ...APPLE_PROBE_DOMAINS,
      "+.push.apple.com",
    ]),
  };

  // 5. 策略组 Fail-Closed 编排（AI / Google / 主代理组移除 DIRECT，末尾追加 REJECT）
  for (const g of config["proxy-groups"] || []) {
    if (!Array.isArray(g.proxies)) continue;

    if (g.name === "AUTO-自动切换") {
      g.proxies = g.proxies.filter((p) => p !== "DIRECT" && p !== "REJECT");
      continue;
    }

    if (g.name === "AI-人工智能") {
      const rest = g.proxies.filter(
        (p) =>
          p !== "PROXY-代理" &&
          p !== "AUTO-自动切换" &&
          p !== "DIRECT" &&
          p !== "REJECT"
      );
      g.proxies = addUnique(["PROXY-代理", "AUTO-自动切换"], [...rest, "REJECT"]);
      continue;
    }

    if (g.name === "GOOGLE-谷歌") {
      const rest = g.proxies.filter(
        (p) =>
          p !== "PROXY-代理" &&
          p !== "AI-人工智能" &&
          p !== "AUTO-自动切换" &&
          p !== "DIRECT" &&
          p !== "REJECT"
      );
      g.proxies = addUnique(
        ["PROXY-代理", "AI-人工智能", "AUTO-自动切换"],
        [...rest, "REJECT"]
      );
      continue;
    }

    if (FAIL_CLOSED_SELECT_GROUPS.includes(g.name)) {
      g.proxies = g.proxies.filter((p) => p !== "DIRECT");
      if (!g.proxies.includes("REJECT")) g.proxies.push("REJECT");
    }
  }

  // 6. 规则防泄露清洗与置顶直连注入
  if (Array.isArray(config.rules)) {
    config.rules = config.rules
      // 移除未带 no-resolve 的境外国家直连规则，避免对所有域名强制发起本地 DNS 解析造成泄露
      .filter(
        (r) =>
          !(
            typeof r === "string" &&
            r.trim().startsWith("GEOIP,DE,") &&
            !r.includes("no-resolve")
          )
      )
      // 修正 GEOIP,CN,DIRECT 缺失 no-resolve
      .map((r) => {
        if (typeof r === "string" && r.trim() === "GEOIP,CN,DIRECT") {
          return "GEOIP,CN,DIRECT,no-resolve";
        }
        return r;
      });

    // 在 MATCH 前补齐微信海外段 ASN 直连（改善微信图片/语音/登录连通性）
    const hasTencentAsn = config.rules.some(
      (r) => typeof r === "string" && r.startsWith("IP-ASN,132203,")
    );
    if (!hasTencentAsn) {
      const matchIdx = config.rules.findIndex(
        (r) => typeof r === "string" && r.startsWith("MATCH,")
      );
      if (matchIdx >= 0) {
        config.rules.splice(matchIdx, 0, "IP-ASN,132203,DIRECT,no-resolve");
      }
    }

    const wantedPrepend = buildPrependRules();
    const existingSet = new Set(config.rules);
    const toPrepend = wantedPrepend.filter((r) => !existingSet.has(r));
    if (toPrepend.length > 0) {
      config.rules = toPrepend.concat(config.rules);
    }
  }

  return config;
}

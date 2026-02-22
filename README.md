# MicroFoundry 教學：部署 Spring PetClinic 微服務至 Kubernetes

> 從零開始，使用 MicroFoundry 的 `mf push` 指令，將 7 個 Spring Boot 微服務部署到本機 Kind Kubernetes 叢集。

> [!IMPORTANT]
> **部署完成後，必須完成以下兩個步驟才能在瀏覽器中存取服務：**
> 1. 設定 `/etc/hosts` — 請完成 [4.5 設定本機 DNS](#45-設定本機-dnsetc/hosts)，否則瀏覽器會出現 `DNS_PROBE_FINISHED_NXDOMAIN` 錯誤
> 2. 設定 TLS 憑證 — 請完成 [4.6 設定 TLS 憑證](#46-設定-tls-憑證解決-chrome-https-強制跳轉)，否則 Chrome 會出現 `ERR_CERT_AUTHORITY_INVALID` 錯誤（`.dev` 域名會被 Chrome 強制走 HTTPS）
>
> 快速設定 `/etc/hosts`（需要 sudo 密碼）：
> ```bash
> echo '127.0.0.1 config-server.cf-local.dev discovery-server.cf-local.dev customers-service.cf-local.dev vets-service.cf-local.dev visits-service.cf-local.dev api-gateway.cf-local.dev admin-server.cf-local.dev' | sudo tee -a /etc/hosts
> ```

---

## 目錄

1. [前言](#1-前言)
2. [架構總覽](#2-架構總覽)
3. [環境需求](#3-環境需求)
4. [環境準備](#4-環境準備)
5. [準備 PetClinic 服務](#5-準備-petclinic-服務)
6. [使用 mf push 部署](#6-使用-mf-push-部署)
7. [驗證部署](#7-驗證部署)
8. [疑難排解](#8-疑難排解)
9. [清理環境](#9-清理環境)
10. [附錄](#10-附錄)

---

## 1. 前言

### 什麼是 MicroFoundry？

MicroFoundry 是一套開源的 Kubernetes 應用程式部署平台，提供類似 Cloud Foundry 的 `cf push` 開發者體驗。透過一個簡單的 `mf push` 指令，開發者可以將應用程式部署到 Kubernetes 叢集，而不需要手動撰寫 Deployment、Service、Ingress 等 YAML 資源檔案。

MicroFoundry 會自動為你的應用程式建立：
- **Deployment** — 管理應用程式的 Pod 副本
- **Service** — 提供叢集內部的網路存取
- **Ingress** — 設定外部 HTTP 路由規則

### 什麼是 Spring PetClinic Microservices？

[Spring PetClinic Microservices](https://github.com/spring-petclinic/spring-petclinic-microservices) 是 Spring 官方維護的微服務示範專案，將經典的 PetClinic 寵物診所應用程式拆分成多個獨立的 Spring Boot 微服務。這個專案經常被用來展示 Spring Cloud 生態系統（包括 Config Server、Eureka、API Gateway 等）在微服務架構中的應用。

### 本教學的目標

本教學將帶領你完成以下任務：

1. 建立本機 Kind Kubernetes 叢集
2. 安裝 MicroFoundry 控制平面（透過 Helm）
3. 使用 `mf push` 依序部署 7 個 Spring PetClinic 微服務
4. 驗證所有服務正常運作，包含 Eureka 服務註冊、API 端點回應、Web UI 存取

完成後，你將擁有一個完整運行的微服務架構應用程式，並深入理解 MicroFoundry 如何簡化 Kubernetes 的部署流程。

---

## 2. 架構總覽

以下為本教學部署完成後的架構圖：

```
                              +--------------------------+
                              |     使用者瀏覽器          |
                              +-----------+--------------+
                                          |
                                          | HTTP (port 80)
                                          v
+-------------------------------------------------------------------------+
|  Kind Cluster (mf-petclinic)                                            |
|                                                                         |
|  +-------------------------------------------------------------------+  |
|  |  nginx Ingress Controller                                         |  |
|  |                                                                   |  |
|  |  *.cf-local.dev  ──>  路由到對應的 K8s Service                     |  |
|  +---+----------+----------+----------+----------+----------+--------+  |
|      |          |          |          |          |          |           |
|      v          v          v          v          v          v           |
|  +--------+ +--------+ +--------+ +--------+ +--------+ +--------+    |
|  |  api   | |  admin  | | custom | |  vets  | | visits | |discover|    |
|  |gateway | | server  | |  ers   | |service | |service | |  y     |    |
|  |        | |        | |service | |        | |        | | server |    |
|  +---+----+ +---+----+ +---+----+ +---+----+ +---+----+ +---+----+    |
|      |          |          |          |          |          ^           |
|      |          |          +----------+----------+----------+           |
|      |          |          |   Eureka 服務註冊與發現                     |
|      |          +----------+                                           |
|      |                     |                                           |
|      +---------------------+                                           |
|                            v                                           |
|                      +-----------+                                     |
|                      |  config   |                                     |
|                      |  server   |                                     |
|                      +-----------+                                     |
|                                                                         |
|  +-------------------------------------------------------------------+  |
|  |  MicroFoundry 控制平面 (namespace: microfoundry)                   |  |
|  |  - MF Admin Server (管理 Deployment/Service/Ingress)               |  |
|  +-------------------------------------------------------------------+  |
+-------------------------------------------------------------------------+
```

### 服務說明

| 服務名稱 | 說明 | 對外網址 |
|----------|------|---------|
| **config-server** | Spring Cloud Config Server，集中式組態管理 | `https://config-server.cf-local.dev/` |
| **discovery-server** | Eureka Server，服務註冊與發現 | `https://discovery-server.cf-local.dev/` |
| **customers-service** | 顧客與寵物資料管理 | `https://customers-service.cf-local.dev/` |
| **vets-service** | 獸醫師資料管理 | `https://vets-service.cf-local.dev/` |
| **visits-service** | 看診紀錄管理 | `https://visits-service.cf-local.dev/` |
| **api-gateway** | Spring Cloud Gateway，統一 API 入口 + Web UI | `https://api-gateway.cf-local.dev/` |
| **admin-server** | Spring Boot Admin，服務監控面板 | `https://admin-server.cf-local.dev/` |

### 服務啟動順序

部署時必須依照以下順序，因為服務之間存在依賴關係：

```
Phase 1: config-server ──> discovery-server    （基礎服務）
Phase 2: customers-service, vets-service, visits-service  （業務服務）
Phase 3: api-gateway, admin-server             （閘道與管理）
```

- **config-server** 必須最先啟動，所有其他服務會從它取得組態
- **discovery-server** 依賴 config-server，其他服務會向它註冊
- 業務服務與閘道服務依賴 config-server 和 discovery-server

---

## 3. 環境需求

在開始之前，請確認你的電腦已安裝以下工具：

| 工具 | 最低版本 | 用途 | 安裝指引 |
|------|---------|------|---------|
| **Docker** | 20.10+ | 容器引擎，用於建置映像檔與運行 Kind | [docker.com](https://docs.docker.com/get-docker/) |
| **Kind** | 0.20+ | 本機 Kubernetes 叢集 (Kubernetes IN Docker) | [kind.sigs.k8s.io](https://kind.sigs.k8s.io/docs/user/quick-start/#installation) |
| **kubectl** | 1.28+ | Kubernetes 命令列工具 | [kubernetes.io](https://kubernetes.io/docs/tasks/tools/) |
| **Helm** | 3.12+ | Kubernetes 套件管理器 | [helm.sh](https://helm.sh/docs/intro/install/) |
| **MicroFoundry CLI (mf)** | 0.5.0+ | MicroFoundry 命令列工具 | 見下方說明 |

### 系統資源建議

由於本教學會同時運行 7 個 Spring Boot 微服務，建議你的電腦至少具備：

- **記憶體 (RAM)**：8 GB 以上（建議 16 GB）
- **磁碟空間**：10 GB 可用空間
- **CPU**：4 核心以上

> **注意**：每個 Spring Boot 服務需要約 768 MB 記憶體。7 個服務合計約需要 5.4 GB，加上 Kind 叢集本身與 nginx Ingress Controller 的開銷，至少需要 8 GB RAM。

### 確認工具安裝

執行以下指令確認所有工具已正確安裝：

```bash
docker version
kind version
kubectl version --client
helm version
mf version
```

---

## 4. 環境準備

### 4.1 建立 Kind Kubernetes 叢集

首先，建立 Kind 叢集組態檔。這份組態會將主機的 80 和 443 連接埠對映到叢集內部，讓我們可以透過瀏覽器直接存取 Ingress 資源：

**檔案：`kind-config.yaml`**

```yaml
kind: Cluster
apiVersion: kind.x-k8s.io/v1alpha4
nodes:
  - role: control-plane
    kubeadmConfigPatches:
      - |
        kind: InitConfiguration
        nodeRegistration:
          kubeletExtraArgs:
            node-labels: "ingress-ready=true"
    extraPortMappings:
      - containerPort: 80
        hostPort: 80
        protocol: TCP
      - containerPort: 443
        hostPort: 443
        protocol: TCP
```

建立叢集：

```bash
kind create cluster --name mf-petclinic --config kind-config.yaml
```

確認叢集已建立且 kubectl 已連接：

```bash
kubectl cluster-info --context kind-mf-petclinic
kubectl get nodes
```

你應該會看到一個 `Ready` 狀態的控制平面節點。

### 4.2 安裝 nginx Ingress Controller

Kind 叢集需要安裝 nginx Ingress Controller 來處理 HTTP 流量路由。使用 Kind 專用的安裝方式：

```bash
kubectl apply -f https://raw.githubusercontent.com/kubernetes/ingress-nginx/main/deploy/static/provider/kind/deploy.yaml
```

等待 Ingress Controller 就緒：

```bash
kubectl wait --namespace ingress-nginx \
  --for=condition=ready pod \
  --selector=app.kubernetes.io/component=controller \
  --timeout=120s
```

### 4.3 安裝 MicroFoundry（透過 Helm）

MicroFoundry 的控制平面（Admin Server）需要部署到 Kubernetes 叢集中。使用 Helm Chart 安裝：

首先，建立命名空間並設定必要的標籤與註記（Helm 要求）：

```bash
kubectl create namespace microfoundry

kubectl label ns microfoundry app.kubernetes.io/managed-by=Helm

kubectl annotate ns microfoundry \
  meta.helm.sh/release-name=microfoundry \
  meta.helm.sh/release-namespace=microfoundry
```

接著安裝 MicroFoundry Helm Chart：

```bash
helm install microfoundry /path/to/deploy/helm/microfoundry \
  --namespace microfoundry \
  --set image.pullPolicy=Never \
  --set config.kubernetes.active=kind-mf-petclinic \
  --set 'config.kubernetes.clusters.kind-mf-petclinic.name=kind-mf-petclinic' \
  --set 'config.kubernetes.clusters.kind-mf-petclinic.context=kind-mf-petclinic' \
  --set 'config.kubernetes.clusters.kind-mf-petclinic.namespace=microfoundry' \
  --set 'config.kubernetes.clusters.kind-mf-petclinic.domain=cf-local.dev' \
  --set 'config.kubernetes.clusters.kind-mf-petclinic.provider=kind' \
  --set 'config.kubernetes.clusters.kind-mf-petclinic.enabled=true' \
  --set 'config.kubernetes.clusters.kind-mf-petclinic.ingress_class=nginx' \
  --timeout 3m
```

> **說明**：`/path/to/deploy/helm/microfoundry` 請替換為你實際存放 MicroFoundry Helm Chart 的路徑。`image.pullPolicy=Never` 表示使用本機已載入的映像檔。

確認 MicroFoundry 已成功部署：

```bash
kubectl get pods -n microfoundry
```

你應該會看到 MicroFoundry Admin Server Pod 處於 `Running` 狀態。

### 4.4 設定 MicroFoundry CLI

MicroFoundry CLI 的設定檔位於 `~/.mf/mf.yaml`。建立或編輯這個檔案：

```bash
mkdir -p ~/.mf
```

**檔案：`~/.mf/mf.yaml`**

```yaml
kubernetes:
  active: "kind-mf-petclinic"
  clusters:
    kind-mf-petclinic:
      name: "kind-mf-petclinic"
      context: "kind-mf-petclinic"
      namespace: "microfoundry"
      domain: "cf-local.dev"
      provider: "kind"
      enabled: true
      ingress_class: "nginx"
```

> **重要**：`active` 欄位的值必須與 `clusters` 底下的某個 key 完全一致。這告訴 MicroFoundry CLI 要連接到哪個 Kubernetes 叢集。

確認 CLI 設定正確：

```bash
mf target
```

### 4.5 設定本機 DNS（/etc/hosts）

> [!CAUTION]
> **此步驟為必要步驟！** 若未設定 `/etc/hosts`，瀏覽器將無法解析 `*.cf-local.dev` 網域，
> 會出現 `DNS_PROBE_FINISHED_NXDOMAIN` 錯誤而無法存取任何服務。

由於我們使用 `*.cf-local.dev` 作為域名，需要在 `/etc/hosts` 中加入對應的記錄，讓瀏覽器能解析這些域名到本機的 Kind 叢集。

**方法一**（單行指令）：

```bash
echo '127.0.0.1 config-server.cf-local.dev discovery-server.cf-local.dev customers-service.cf-local.dev vets-service.cf-local.dev visits-service.cf-local.dev api-gateway.cf-local.dev admin-server.cf-local.dev' | sudo tee -a /etc/hosts
```

**方法二**（多行格式，較易閱讀）：

```bash
sudo tee -a /etc/hosts << 'EOF'

# MicroFoundry PetClinic Tutorial
127.0.0.1 config-server.cf-local.dev
127.0.0.1 discovery-server.cf-local.dev
127.0.0.1 customers-service.cf-local.dev
127.0.0.1 vets-service.cf-local.dev
127.0.0.1 visits-service.cf-local.dev
127.0.0.1 api-gateway.cf-local.dev
127.0.0.1 admin-server.cf-local.dev
EOF
```

設定完成後，驗證 DNS 是否生效：

```bash
# 應該回傳 127.0.0.1
ping -c 1 api-gateway.cf-local.dev | head -1
```

> **提示**：教學完成後記得移除這些記錄。可以使用 `sudo vi /etc/hosts` 手動編輯。

### 4.6 設定 TLS 憑證（解決 Chrome HTTPS 強制跳轉）

> [!WARNING]
> `.dev` 是 Google 擁有的頂級域名，Chrome 瀏覽器會將所有 `.dev` 域名強制導向 HTTPS（HSTS Preload）。
> 由於我們的 Ingress 預設只支援 HTTP，Chrome 會顯示 `ERR_CERT_AUTHORITY_INVALID` 錯誤而**完全無法存取**。
> 以下步驟使用 [mkcert](https://github.com/FiloSoFic/mkcert) 建立本機信任的憑證，讓 Chrome 可以正常透過 HTTPS 存取。
>
> **替代方案**：使用 Firefox 瀏覽器可以直接透過 HTTP 存取，不受 HSTS Preload 限制。

#### 步驟 1：安裝 mkcert 及相依套件

`mkcert` 是一個零設定的本機 CA 工具，產生的憑證會被系統和瀏覽器自動信任（不會出現憑證警告）。

```bash
# 安裝 libnss3-tools（讓 mkcert 能將 CA 加入 Chrome 的信任清單）
sudo apt-get install -y libnss3-tools

# 下載 mkcert
curl -sL 'https://dl.filippo.io/mkcert/latest?for=linux/amd64' -o /tmp/mkcert
chmod +x /tmp/mkcert
```

> **macOS 使用者**：可以用 `brew install mkcert` 安裝。

#### 步驟 2：安裝本機 CA 到系統信任清單

```bash
/tmp/mkcert -install
```

你應該會看到 `The local CA is now installed in the system trust store!` 的訊息。

#### 步驟 3：產生萬用字元憑證

```bash
/tmp/mkcert -key-file /tmp/cf-local-dev.key -cert-file /tmp/cf-local-dev.crt \
  "*.cf-local.dev" cf-local.dev
```

#### 步驟 4：將憑證儲存為 Kubernetes Secret

```bash
kubectl create secret tls cf-local-dev-tls \
  --cert=/tmp/cf-local-dev.crt --key=/tmp/cf-local-dev.key \
  -n microfoundry
```

#### 步驟 5：為所有 Ingress 加上 TLS 設定

```bash
for svc in api-gateway discovery-server admin-server config-server \
           customers-service vets-service visits-service; do
  kubectl patch ingress "$svc" -n microfoundry --type merge -p "{
    \"spec\": {
      \"tls\": [{
        \"hosts\": [\"${svc}.cf-local.dev\"],
        \"secretName\": \"cf-local-dev-tls\"
      }]
    }
  }"
done
```

#### 步驟 6：驗證 HTTPS 可用

```bash
# 不需要 -k 參數，因為系統已信任 mkcert 的 CA
curl -s https://api-gateway.cf-local.dev/
```

在 Chrome 瀏覽器開啟 `https://api-gateway.cf-local.dev/`，應該可以**直接存取**，不會出現任何憑證警告。

> **提示**：如果 Chrome 仍顯示錯誤，嘗試清除瀏覽資料（`Ctrl+Shift+Delete`）或使用無痕模式開啟。

---

## 5. 準備 PetClinic 服務

### 5.1 專案檔案結構

本教學的完整檔案結構如下：

```
microfoundry_tutorial/
├── README.md                     # 本教學文件
├── kind-config.yaml              # Kind 叢集組態
├── petclinic/
│   ├── config-server/
│   │   ├── Dockerfile            # 薄型 Dockerfile
│   │   └── manifest.yml          # MicroFoundry 部署描述檔
│   ├── discovery-server/
│   │   ├── Dockerfile
│   │   └── manifest.yml
│   ├── customers-service/
│   │   ├── Dockerfile
│   │   └── manifest.yml
│   ├── vets-service/
│   │   ├── Dockerfile
│   │   └── manifest.yml
│   ├── visits-service/
│   │   ├── Dockerfile
│   │   └── manifest.yml
│   ├── api-gateway/
│   │   ├── Dockerfile
│   │   └── manifest.yml
│   └── admin-server/
│       ├── Dockerfile
│       └── manifest.yml
└── scripts/
    ├── deploy-all.sh             # 自動化部署腳本
    ├── verify.sh                 # 驗證腳本
    └── cleanup.sh                # 清理腳本
```

### 5.2 薄型 Dockerfile 策略

Spring PetClinic Microservices 官方已在 Docker Hub 上提供預先建置好的映像檔。我們不需要自己編譯 Java 程式碼，只需建立「薄型 Dockerfile」（Thin Dockerfile），從 Docker Hub 拉取即可：

以 customers-service 為例：

```dockerfile
FROM springcommunity/spring-petclinic-customers-service:latest
```

沒錯，就只有這一行。每個服務的 Dockerfile 都只是一個 `FROM` 指令。

全部 7 個服務的 Dockerfile：

| 服務 | Dockerfile 內容 |
|------|----------------|
| config-server | `FROM springcommunity/spring-petclinic-config-server:latest` |
| discovery-server | `FROM springcommunity/spring-petclinic-discovery-server:latest` |
| customers-service | `FROM springcommunity/spring-petclinic-customers-service:latest` |
| vets-service | `FROM springcommunity/spring-petclinic-vets-service:latest` |
| visits-service | `FROM springcommunity/spring-petclinic-visits-service:latest` |
| api-gateway | `FROM springcommunity/spring-petclinic-api-gateway:latest` |
| admin-server | `FROM springcommunity/spring-petclinic-admin-server:latest` |

> **為什麼需要薄型 Dockerfile？** 因為 MicroFoundry 的 `mf push` 需要一個 Dockerfile 來建置映像檔。即使我們直接使用上游映像檔，也需要這個 Dockerfile 做為 Docker Build 的入口。此外，這個模式讓你可以在需要時輕鬆加入自訂層（如額外的設定檔或 agent）。

### 5.3 manifest.yml 格式說明

`manifest.yml` 是 MicroFoundry 的部署描述檔，定義應用程式的名稱、記憶體、路由和環境變數。其語法類似 Cloud Foundry 的 manifest 格式：

```yaml
applications:
  - name: <應用程式名稱>
    memory: <記憶體限制>
    instances: <副本數量>
    routes:
      - route: <域名>
    env:
      <環境變數名稱>: <值>
```

以 customers-service 為例，完整的 `manifest.yml`：

```yaml
applications:
  - name: customers-service
    memory: 768M
    instances: 1
    routes:
      - route: customers-service.cf-local.dev
    env:
      SERVER_PORT: "8080"
      SPRING_PROFILES_ACTIVE: "default"
      SPRING_CONFIG_IMPORT: "configserver:http://config-server.microfoundry.svc.cluster.local:80"
      JAVA_TOOL_OPTIONS: "-Deureka.client.service-url.defaultZone=http://discovery-server.microfoundry.svc.cluster.local:80/eureka -Deureka.instance.hostname=customers-service.microfoundry.svc.cluster.local -Deureka.instance.prefer-ip-address=false -Deureka.instance.non-secure-port=80"
```

各欄位說明：

| 欄位 | 說明 |
|------|------|
| `name` | 應用程式名稱，也是 Kubernetes Deployment/Service/Ingress 的名稱 |
| `memory` | 記憶體限制。Spring Boot 至少需要 768M，否則會因 OOM 被終止 |
| `instances` | 副本數量，對應 Kubernetes Deployment 的 `replicas` |
| `routes` | HTTP 路由，MicroFoundry 會自動建立對應的 Ingress 資源 |
| `env` | 環境變數，會注入到容器中 |

### 5.4 關鍵環境變數詳解

#### SERVER_PORT: "8080"

MicroFoundry 預設所有應用程式監聽 8080 連接埠。K8s Service 的連接埠為 80，會將流量轉發到 Pod 的 8080 連接埠。

#### SPRING_PROFILES_ACTIVE: "default"

> **這是最重要的設定。**

Spring PetClinic 的 Docker 映像檔內建 `SPRING_PROFILES_ACTIVE=docker`，這個 profile 會硬編碼以下設定：
- Config Server 位址：`config-server:8888`
- Eureka Server 位址：`discovery-server:8761`

這些位址在 Kubernetes 環境中是**錯誤的**，因為：
- MicroFoundry 建立的 K8s Service 使用的是 port 80（不是 8888 或 8761）
- 服務的 DNS 名稱格式是 `<name>.microfoundry.svc.cluster.local`（不是簡單的 `config-server`）

將 `SPRING_PROFILES_ACTIVE` 設為 `"default"` 後，這些硬編碼的設定會被停用，讓我們可以透過環境變數提供正確的 URL。

#### SPRING_CONFIG_IMPORT

告訴 Spring Boot 從哪裡載入集中式組態：

```
configserver:http://config-server.microfoundry.svc.cluster.local:80
```

這是 config-server 在 Kubernetes 叢集內部的 DNS 名稱加上 Service port 80。

#### JAVA_TOOL_OPTIONS（Eureka 設定）

> **為什麼不直接用環境變數 `EUREKA_CLIENT_SERVICEURL_DEFAULTZONE`？**
>
> 因為 Spring Cloud Netflix 有一個已知的 Bug：`defaultZone` 是一個 `Map<String, String>` 類型的屬性，Spring Boot 的環境變數綁定機制無法正確處理 Map 類型中嵌套的 key。因此，必須使用 `JAVA_TOOL_OPTIONS` 搭配 JVM 系統屬性 (`-D`) 來設定。

`JAVA_TOOL_OPTIONS` 包含以下 JVM 參數：

```
-Deureka.client.service-url.defaultZone=http://discovery-server.microfoundry.svc.cluster.local:80/eureka
-Deureka.instance.hostname=<服務名稱>.microfoundry.svc.cluster.local
-Deureka.instance.prefer-ip-address=false
-Deureka.instance.non-secure-port=80
```

| 參數 | 說明 |
|------|------|
| `eureka.client.service-url.defaultZone` | Eureka Server 的 URL（叢集內部 DNS） |
| `eureka.instance.hostname` | 該服務在 Eureka 中註冊的主機名稱 |
| `eureka.instance.prefer-ip-address=false` | 使用 hostname 而非 IP 進行服務間通訊 |
| `eureka.instance.non-secure-port=80` | 告訴 Eureka 該服務的存取連接埠是 80（K8s Service port） |

### 5.5 七個服務的 manifest.yml 完整內容

#### config-server/manifest.yml

```yaml
applications:
  - name: config-server
    memory: 768M
    instances: 1
    routes:
      - route: config-server.cf-local.dev
    env:
      SERVER_PORT: "8080"
      SPRING_PROFILES_ACTIVE: "default"
```

> config-server 不需要 `SPRING_CONFIG_IMPORT`（它自己就是 Config Server），也不需要 Eureka 設定（它不註冊到 Eureka）。

#### discovery-server/manifest.yml

```yaml
applications:
  - name: discovery-server
    memory: 768M
    instances: 1
    routes:
      - route: discovery-server.cf-local.dev
    env:
      SERVER_PORT: "8080"
      SPRING_PROFILES_ACTIVE: "default"
      SPRING_CONFIG_IMPORT: "configserver:http://config-server.microfoundry.svc.cluster.local:80"
      JAVA_TOOL_OPTIONS: "-Deureka.instance.hostname=discovery-server.microfoundry.svc.cluster.local -Deureka.instance.prefer-ip-address=false -Deureka.instance.non-secure-port=80 -Deureka.client.register-with-eureka=false -Deureka.client.fetch-registry=false"
```

> discovery-server 是 Eureka Server 本身，所以設定 `register-with-eureka=false` 和 `fetch-registry=false`，表示它不向自己註冊。

#### customers-service/manifest.yml

```yaml
applications:
  - name: customers-service
    memory: 768M
    instances: 1
    routes:
      - route: customers-service.cf-local.dev
    env:
      SERVER_PORT: "8080"
      SPRING_PROFILES_ACTIVE: "default"
      SPRING_CONFIG_IMPORT: "configserver:http://config-server.microfoundry.svc.cluster.local:80"
      JAVA_TOOL_OPTIONS: "-Deureka.client.service-url.defaultZone=http://discovery-server.microfoundry.svc.cluster.local:80/eureka -Deureka.instance.hostname=customers-service.microfoundry.svc.cluster.local -Deureka.instance.prefer-ip-address=false -Deureka.instance.non-secure-port=80"
```

#### vets-service/manifest.yml

```yaml
applications:
  - name: vets-service
    memory: 768M
    instances: 1
    routes:
      - route: vets-service.cf-local.dev
    env:
      SERVER_PORT: "8080"
      SPRING_PROFILES_ACTIVE: "default"
      SPRING_CONFIG_IMPORT: "configserver:http://config-server.microfoundry.svc.cluster.local:80"
      JAVA_TOOL_OPTIONS: "-Deureka.client.service-url.defaultZone=http://discovery-server.microfoundry.svc.cluster.local:80/eureka -Deureka.instance.hostname=vets-service.microfoundry.svc.cluster.local -Deureka.instance.prefer-ip-address=false -Deureka.instance.non-secure-port=80"
```

#### visits-service/manifest.yml

```yaml
applications:
  - name: visits-service
    memory: 768M
    instances: 1
    routes:
      - route: visits-service.cf-local.dev
    env:
      SERVER_PORT: "8080"
      SPRING_PROFILES_ACTIVE: "default"
      SPRING_CONFIG_IMPORT: "configserver:http://config-server.microfoundry.svc.cluster.local:80"
      JAVA_TOOL_OPTIONS: "-Deureka.client.service-url.defaultZone=http://discovery-server.microfoundry.svc.cluster.local:80/eureka -Deureka.instance.hostname=visits-service.microfoundry.svc.cluster.local -Deureka.instance.prefer-ip-address=false -Deureka.instance.non-secure-port=80"
```

#### api-gateway/manifest.yml

```yaml
applications:
  - name: api-gateway
    memory: 768M
    instances: 1
    routes:
      - route: api-gateway.cf-local.dev
    env:
      SERVER_PORT: "8080"
      SPRING_PROFILES_ACTIVE: "default"
      SPRING_CONFIG_IMPORT: "configserver:http://config-server.microfoundry.svc.cluster.local:80"
      JAVA_TOOL_OPTIONS: "-Deureka.client.service-url.defaultZone=http://discovery-server.microfoundry.svc.cluster.local:80/eureka -Deureka.instance.hostname=api-gateway.microfoundry.svc.cluster.local -Deureka.instance.prefer-ip-address=false -Deureka.instance.non-secure-port=80"
```

#### admin-server/manifest.yml

```yaml
applications:
  - name: admin-server
    memory: 768M
    instances: 1
    routes:
      - route: admin-server.cf-local.dev
    env:
      SERVER_PORT: "8080"
      SPRING_PROFILES_ACTIVE: "default"
      SPRING_CONFIG_IMPORT: "configserver:http://config-server.microfoundry.svc.cluster.local:80"
      JAVA_TOOL_OPTIONS: "-Deureka.client.service-url.defaultZone=http://discovery-server.microfoundry.svc.cluster.local:80/eureka -Deureka.instance.hostname=admin-server.microfoundry.svc.cluster.local -Deureka.instance.prefer-ip-address=false -Deureka.instance.non-secure-port=80"
```

---

## 6. 使用 mf push 部署

### 6.1 部署流程概述

每個服務的部署流程包含三個步驟：

```
docker build  ──>  kind load  ──>  mf push  ──>  修正 Ingress  ──>  修正 Memory
```

1. **docker build** — 使用薄型 Dockerfile 建置映像檔
2. **kind load** — 將映像檔載入 Kind 叢集（Kind 使用獨立的容器映像儲存區）
3. **mf push** — 使用 MicroFoundry 部署應用程式
4. **修正 Ingress** — 移除 MicroFoundry 自動添加的 `rewrite-target` 註記
5. **修正 Memory** — 確保 memory limits 正確設定為 768Mi

> **為什麼需要 `kind load docker-image`？** Kind 叢集運行在 Docker 容器內，有自己的映像檔儲存區。在本機用 `docker build` 建置的映像檔不會自動出現在 Kind 叢集中，需要手動載入。

> **為什麼需要移除 `rewrite-target` 註記？** MicroFoundry 預設會在 Ingress 資源上添加 `nginx.ingress.kubernetes.io/rewrite-target: /` 註記，這會將所有 URL 路徑改寫為 `/`，導致子路徑（如 `/api/customer/owners`）無法正確路由。移除此註記後，原始路徑會被保留。

### 6.2 Phase 1：部署基礎服務

#### 部署 config-server

```bash
# 建置映像檔
docker build -t microfoundry/config-server:latest petclinic/config-server/

# 載入映像檔到 Kind 叢集
kind load docker-image microfoundry/config-server:latest --name mf-petclinic

# 使用 MicroFoundry 部署
mf push --path petclinic/config-server/

# 移除 rewrite-target 註記
kubectl annotate ingress config-server -n microfoundry \
  nginx.ingress.kubernetes.io/rewrite-target-

# 確保記憶體設定正確
kubectl patch deployment config-server -n microfoundry --type json -p '[
  {"op": "replace", "path": "/spec/template/spec/containers/0/resources/limits/memory", "value": "768Mi"},
  {"op": "replace", "path": "/spec/template/spec/containers/0/resources/requests/memory", "value": "384Mi"}
]'
```

等待 config-server 啟動完成（Spring Boot 需要一些時間初始化）：

```bash
kubectl wait --for=condition=available deployment/config-server \
  -n microfoundry --timeout=240s
```

確認 Pod 運行正常：

```bash
kubectl get pods -n microfoundry -l app=config-server
```

#### 部署 discovery-server

```bash
docker build -t microfoundry/discovery-server:latest petclinic/discovery-server/

kind load docker-image microfoundry/discovery-server:latest --name mf-petclinic

mf push --path petclinic/discovery-server/

kubectl annotate ingress discovery-server -n microfoundry \
  nginx.ingress.kubernetes.io/rewrite-target-

kubectl patch deployment discovery-server -n microfoundry --type json -p '[
  {"op": "replace", "path": "/spec/template/spec/containers/0/resources/limits/memory", "value": "768Mi"},
  {"op": "replace", "path": "/spec/template/spec/containers/0/resources/requests/memory", "value": "384Mi"}
]'

kubectl wait --for=condition=available deployment/discovery-server \
  -n microfoundry --timeout=240s
```

> **檢查點**：在繼續之前，確認 config-server 和 discovery-server 都處於 `Running` 狀態：
> ```bash
> kubectl get pods -n microfoundry
> ```

### 6.3 Phase 2：部署業務服務

業務服務可以依序部署。每個服務的指令結構相同，只需替換服務名稱。

#### 部署 customers-service

```bash
docker build -t microfoundry/customers-service:latest petclinic/customers-service/

kind load docker-image microfoundry/customers-service:latest --name mf-petclinic

mf push --path petclinic/customers-service/

kubectl annotate ingress customers-service -n microfoundry \
  nginx.ingress.kubernetes.io/rewrite-target-

kubectl patch deployment customers-service -n microfoundry --type json -p '[
  {"op": "replace", "path": "/spec/template/spec/containers/0/resources/limits/memory", "value": "768Mi"},
  {"op": "replace", "path": "/spec/template/spec/containers/0/resources/requests/memory", "value": "384Mi"}
]'

kubectl wait --for=condition=available deployment/customers-service \
  -n microfoundry --timeout=180s
```

#### 部署 vets-service

```bash
docker build -t microfoundry/vets-service:latest petclinic/vets-service/

kind load docker-image microfoundry/vets-service:latest --name mf-petclinic

mf push --path petclinic/vets-service/

kubectl annotate ingress vets-service -n microfoundry \
  nginx.ingress.kubernetes.io/rewrite-target-

kubectl patch deployment vets-service -n microfoundry --type json -p '[
  {"op": "replace", "path": "/spec/template/spec/containers/0/resources/limits/memory", "value": "768Mi"},
  {"op": "replace", "path": "/spec/template/spec/containers/0/resources/requests/memory", "value": "384Mi"}
]'

kubectl wait --for=condition=available deployment/vets-service \
  -n microfoundry --timeout=180s
```

#### 部署 visits-service

```bash
docker build -t microfoundry/visits-service:latest petclinic/visits-service/

kind load docker-image microfoundry/visits-service:latest --name mf-petclinic

mf push --path petclinic/visits-service/

kubectl annotate ingress visits-service -n microfoundry \
  nginx.ingress.kubernetes.io/rewrite-target-

kubectl patch deployment visits-service -n microfoundry --type json -p '[
  {"op": "replace", "path": "/spec/template/spec/containers/0/resources/limits/memory", "value": "768Mi"},
  {"op": "replace", "path": "/spec/template/spec/containers/0/resources/requests/memory", "value": "384Mi"}
]'

kubectl wait --for=condition=available deployment/visits-service \
  -n microfoundry --timeout=180s
```

### 6.4 Phase 3：部署閘道與管理服務

#### 部署 api-gateway

```bash
docker build -t microfoundry/api-gateway:latest petclinic/api-gateway/

kind load docker-image microfoundry/api-gateway:latest --name mf-petclinic

mf push --path petclinic/api-gateway/

kubectl annotate ingress api-gateway -n microfoundry \
  nginx.ingress.kubernetes.io/rewrite-target-

kubectl patch deployment api-gateway -n microfoundry --type json -p '[
  {"op": "replace", "path": "/spec/template/spec/containers/0/resources/limits/memory", "value": "768Mi"},
  {"op": "replace", "path": "/spec/template/spec/containers/0/resources/requests/memory", "value": "384Mi"}
]'

kubectl wait --for=condition=available deployment/api-gateway \
  -n microfoundry --timeout=180s
```

#### 部署 admin-server

```bash
docker build -t microfoundry/admin-server:latest petclinic/admin-server/

kind load docker-image microfoundry/admin-server:latest --name mf-petclinic

mf push --path petclinic/admin-server/

kubectl annotate ingress admin-server -n microfoundry \
  nginx.ingress.kubernetes.io/rewrite-target-

kubectl patch deployment admin-server -n microfoundry --type json -p '[
  {"op": "replace", "path": "/spec/template/spec/containers/0/resources/limits/memory", "value": "768Mi"},
  {"op": "replace", "path": "/spec/template/spec/containers/0/resources/requests/memory", "value": "384Mi"}
]'

kubectl wait --for=condition=available deployment/admin-server \
  -n microfoundry --timeout=180s
```

### 6.5 使用自動化部署腳本

如果你不想逐一手動部署每個服務，本教學提供了自動化部署腳本 `scripts/deploy-all.sh`，它會自動完成所有步驟：

```bash
chmod +x scripts/deploy-all.sh
./scripts/deploy-all.sh
```

腳本會：
1. 檢查所有前置工具是否已安裝
2. 確認 Kind 叢集與 MicroFoundry 命名空間存在
3. 依序部署三個階段的服務
4. 自動移除 `rewrite-target` 註記
5. 自動調整記憶體設定
6. 等待每個服務就緒後再部署下一個

---

## 7. 驗證部署

### 7.1 使用 mf apps 檢查

`mf apps` 指令會列出所有已部署的應用程式：

```bash
mf apps
```

你應該會看到 7 個服務，狀態都是 `STARTED`。

### 7.2 檢查 Kubernetes 資源

確認所有 Pod 都在運行：

```bash
kubectl get pods -n microfoundry
```

確認所有 Service 都已建立：

```bash
kubectl get services -n microfoundry
```

確認所有 Ingress 規則：

```bash
kubectl get ingress -n microfoundry
```

### 7.3 測試 API 端點

#### PetClinic Web UI

在瀏覽器中開啟（完成 [4.6 TLS 設定](#46-設定-tls-憑證解決-chrome-https-強制跳轉) 後，使用 HTTPS）：

```
https://api-gateway.cf-local.dev/
```

> 首次存取時 Chrome 會顯示憑證警告，點選「進階」→「繼續前往」即可。

你應該會看到 PetClinic 的首頁，包含導覽列和歡迎頁面。

#### 顧客 API

```bash
curl -s http://api-gateway.cf-local.dev/api/customer/owners | python3 -m json.tool
```

預期回傳 10 位寵物主人的 JSON 資料。

#### 獸醫 API

```bash
curl -s http://api-gateway.cf-local.dev/api/vet/vets | python3 -m json.tool
```

預期回傳 6 位獸醫師的 JSON 資料。

### 7.4 檢查 Eureka Dashboard

在瀏覽器中開啟：

```
https://discovery-server.cf-local.dev/
```

你應該會看到 Eureka Dashboard，並在 "Instances currently registered with Eureka" 區域看到以下 5 個服務：

| Application | Status |
|------------|--------|
| API-GATEWAY | **UP** |
| CUSTOMERS-SERVICE | **UP** |
| VETS-SERVICE | **UP** |
| VISITS-SERVICE | **UP** |
| ADMIN-SERVER | **UP** |

> **注意**：config-server 和 discovery-server 本身不會出現在 Eureka 的註冊列表中，因為它們的角色是提供組態和服務發現，而非業務服務。

### 7.5 檢查 Admin Server

在瀏覽器中開啟：

```
https://admin-server.cf-local.dev/
```

Spring Boot Admin 面板會顯示所有已註冊服務的健康狀態、環境變數、JVM 指標等資訊。

### 7.6 使用驗證腳本

執行自動化驗證腳本，一次檢查所有端點：

```bash
chmod +x scripts/verify.sh
./scripts/verify.sh
```

腳本會檢查：
- 所有 7 個 Deployment 的可用副本數
- `mf apps` 指令的輸出
- API Gateway 的三個端點（首頁、顧客 API、獸醫 API）
- Eureka 中的 5 個服務註冊狀態
- Discovery Server UI 的可用性

---

## 8. 疑難排解

### 8.1 Pod 狀態為 OOMKilled

**症狀**：Pod 反覆重啟，`kubectl describe pod` 顯示 `OOMKilled`。

**原因**：Spring Boot 應用程式的記憶體需求超過容器的記憶體限制。

**解決方法**：確認 memory limits 已設為 768Mi：

```bash
# 檢查當前設定
kubectl get deployment <服務名稱> -n microfoundry -o jsonpath='{.spec.template.spec.containers[0].resources}'

# 修正記憶體
kubectl patch deployment <服務名稱> -n microfoundry --type json -p '[
  {"op": "replace", "path": "/spec/template/spec/containers/0/resources/limits/memory", "value": "768Mi"},
  {"op": "replace", "path": "/spec/template/spec/containers/0/resources/requests/memory", "value": "384Mi"}
]'
```

### 8.2 服務無法連接 config-server

**症狀**：Pod 啟動後持續出現 `Connection refused` 或 `Could not locate PropertySource` 錯誤。

**原因**：
1. config-server 尚未完全啟動
2. `SPRING_PROFILES_ACTIVE` 未設為 `"default"`，導致使用錯誤的 config-server 位址

**解決方法**：

```bash
# 確認 config-server 已就緒
kubectl get pods -n microfoundry -l app=config-server

# 查看服務的環境變數
kubectl get deployment <服務名稱> -n microfoundry -o jsonpath='{.spec.template.spec.containers[0].env}' | python3 -m json.tool

# 確認包含 SPRING_PROFILES_ACTIVE=default
# 確認 SPRING_CONFIG_IMPORT 指向 config-server.microfoundry.svc.cluster.local:80
```

如果 config-server 已在運行但其他服務仍無法連線，嘗試重啟有問題的服務：

```bash
kubectl rollout restart deployment/<服務名稱> -n microfoundry
```

### 8.3 服務未在 Eureka 中註冊

**症狀**：Eureka Dashboard 看不到某些服務。

**原因**：
1. `JAVA_TOOL_OPTIONS` 中的 Eureka URL 不正確
2. 使用了 `EUREKA_CLIENT_SERVICEURL_DEFAULTZONE` 環境變數（無效，見 [5.4 節](#54-關鍵環境變數詳解)的說明）
3. `eureka.instance.hostname` 設定錯誤

**解決方法**：

```bash
# 查看 Pod 日誌中的 Eureka 相關訊息
kubectl logs deployment/<服務名稱> -n microfoundry | grep -i eureka

# 確認 JAVA_TOOL_OPTIONS 設定正確
kubectl get deployment <服務名稱> -n microfoundry \
  -o jsonpath='{.spec.template.spec.containers[0].env[?(@.name=="JAVA_TOOL_OPTIONS")].value}'
```

確認 `JAVA_TOOL_OPTIONS` 包含：
```
-Deureka.client.service-url.defaultZone=http://discovery-server.microfoundry.svc.cluster.local:80/eureka
```

### 8.4 Ingress 返回 503 Service Unavailable

**症狀**：瀏覽器存取 `http://<服務>.cf-local.dev/` 返回 503 錯誤。

**原因**：
1. 對應的 Pod 尚未就緒
2. Service 的連接埠配置不正確
3. Ingress 的 `rewrite-target` 註記未移除

**解決方法**：

```bash
# 檢查 Pod 是否就緒
kubectl get pods -n microfoundry

# 檢查 Service 端點
kubectl get endpoints <服務名稱> -n microfoundry

# 檢查 Ingress 註記
kubectl get ingress <服務名稱> -n microfoundry -o yaml | grep rewrite

# 如果有 rewrite-target 註記，移除它
kubectl annotate ingress <服務名稱> -n microfoundry \
  nginx.ingress.kubernetes.io/rewrite-target-
```

### 8.5 Chrome 顯示 ERR_CERT_AUTHORITY_INVALID 或 HSTS 錯誤

**症狀**：Chrome 瀏覽器顯示「你的連線不是私人連線」，錯誤碼 `NET::ERR_CERT_AUTHORITY_INVALID`，或顯示「目前無法造訪...因為這個網站使用 HSTS」。

**原因**：`.dev` 是 Google 擁有的頂級域名，Chrome 會強制所有 `.dev` 域名使用 HTTPS（HSTS Preload）。若 Ingress 沒有設定受信任的 TLS 憑證，Chrome 會完全拒絕連線（HSTS 模式下連「繼續前往」的選項都不會出現）。

**解決方法**：

1. **建議**：按照 [4.6 節](#46-設定-tls-憑證解決-chrome-https-強制跳轉) 使用 `mkcert` 建立本機信任的憑證（Chrome 不會出現任何警告）
2. **替代方案**：使用 Firefox 瀏覽器（不受 HSTS Preload 限制，可直接用 HTTP 存取）

### 8.6 無法解析域名 *.cf-local.dev

**症狀**：`curl: (6) Could not resolve host: api-gateway.cf-local.dev`

**原因**：`/etc/hosts` 未設定對應的 DNS 記錄。

**解決方法**：回到 [4.5 節](#45-設定本機-dnsetc/hosts) 設定 `/etc/hosts`。

### 8.7 docker build 成功但 mf push 找不到映像檔

**症狀**：`mf push` 執行後 Pod 顯示 `ImagePullBackOff` 或 `ErrImageNeverPull`。

**原因**：映像檔沒有載入到 Kind 叢集。

**解決方法**：

```bash
# 確認映像檔已載入
docker exec mf-petclinic-control-plane crictl images | grep <服務名稱>

# 如果沒有，重新載入
kind load docker-image microfoundry/<服務名稱>:latest --name mf-petclinic
```

### 8.8 查看服務日誌

排查問題時，檢視 Pod 日誌是最有效的方式：

```bash
# 查看當前日誌
kubectl logs deployment/<服務名稱> -n microfoundry

# 持續追蹤日誌（即時輸出）
kubectl logs deployment/<服務名稱> -n microfoundry -f

# 查看前一個 Pod 的日誌（如果 Pod 已重啟）
kubectl logs deployment/<服務名稱> -n microfoundry --previous

# 查看特定 Pod 的日誌
kubectl logs <pod-name> -n microfoundry
```

---

## 9. 清理環境

完成教學後，使用以下步驟清理所有資源。

### 使用清理腳本

最快的方式是執行清理腳本：

```bash
chmod +x scripts/cleanup.sh
./scripts/cleanup.sh
```

### 手動清理

如果你想手動清理：

#### 9.1 刪除 Kind 叢集

```bash
kind delete cluster --name mf-petclinic
```

這會刪除整個 Kubernetes 叢集，包括所有 Deployment、Service、Ingress 和 Pod。

#### 9.2 移除本機 Docker 映像檔

```bash
docker rmi microfoundry/config-server:latest
docker rmi microfoundry/discovery-server:latest
docker rmi microfoundry/customers-service:latest
docker rmi microfoundry/vets-service:latest
docker rmi microfoundry/visits-service:latest
docker rmi microfoundry/api-gateway:latest
docker rmi microfoundry/admin-server:latest
```

清理懸空映像檔：

```bash
docker image prune -f
```

#### 9.3 移除 /etc/hosts 記錄

編輯 `/etc/hosts` 移除教學中新增的記錄：

```bash
sudo vi /etc/hosts
# 刪除 "# MicroFoundry PetClinic Tutorial" 以下的記錄
```

#### 9.4 移除 MicroFoundry CLI 設定（可選）

```bash
rm -rf ~/.mf
```

#### 9.5 移除 MicroFoundry CLI 二進位檔（可選）

```bash
sudo rm /usr/local/bin/mf
```

---

## 10. 附錄

### 附錄 A：MicroFoundry 常用指令參考

| 指令 | 說明 | 範例 |
|------|------|------|
| `mf push` | 部署應用程式 | `mf push --path petclinic/api-gateway/` |
| `mf apps` | 列出所有已部署的應用程式 | `mf apps` |
| `mf app <name>` | 檢視特定應用程式的詳細資訊 | `mf app customers-service` |
| `mf delete <name>` | 刪除已部署的應用程式 | `mf delete customers-service` |
| `mf logs <name>` | 檢視應用程式日誌 | `mf logs api-gateway` |
| `mf target` | 顯示當前目標叢集資訊 | `mf target` |
| `mf version` | 顯示 CLI 版本 | `mf version` |

### 附錄 B：MicroFoundry 建立的 Kubernetes 資源

當你執行 `mf push --path petclinic/customers-service/` 時，MicroFoundry 會自動建立以下 Kubernetes 資源：

**Deployment**
```
名稱:      customers-service
命名空間:  microfoundry
副本數:    1
映像檔:    microfoundry/customers-service:latest
連接埠:    8080
```

**Service**
```
名稱:      customers-service
類型:      ClusterIP
連接埠:    80 -> 8080
```

**Ingress**
```
名稱:      customers-service
Class:     nginx
Host:      customers-service.cf-local.dev
Path:      /
Backend:   customers-service:80
```

### 附錄 C：Kubernetes 叢集內部服務發現

在 Kubernetes 叢集內部，服務之間透過 DNS 名稱互相存取。完整的 DNS 格式為：

```
<服務名稱>.<命名空間>.svc.cluster.local
```

本教學中所有服務的叢集內部 DNS 名稱：

| 服務 | 叢集內部 DNS | 連接埠 |
|------|-------------|-------|
| config-server | `config-server.microfoundry.svc.cluster.local` | 80 |
| discovery-server | `discovery-server.microfoundry.svc.cluster.local` | 80 |
| customers-service | `customers-service.microfoundry.svc.cluster.local` | 80 |
| vets-service | `vets-service.microfoundry.svc.cluster.local` | 80 |
| visits-service | `visits-service.microfoundry.svc.cluster.local` | 80 |
| api-gateway | `api-gateway.microfoundry.svc.cluster.local` | 80 |
| admin-server | `admin-server.microfoundry.svc.cluster.local` | 80 |

> **注意**：K8s Service 的連接埠是 80（不是應用程式的 8080）。因此 Eureka 的 `non-secure-port` 必須設為 80，Config Server 的 URL 也是使用 port 80。

### 附錄 D：manifest.yml 與 Cloud Foundry manifest 的差異

如果你有 Cloud Foundry 的使用經驗，以下是 MicroFoundry manifest.yml 的差異對照：

| 功能 | Cloud Foundry | MicroFoundry |
|------|--------------|--------------|
| 基本格式 | 相同的 YAML 結構 | 相同 |
| buildpack | `buildpacks:` | 不支援（使用 Dockerfile） |
| 路由 | `routes: [{route: ...}]` | 相同 |
| 記憶體 | `memory: 768M` | 相同（對應 K8s resources.limits.memory） |
| 實體數 | `instances: 1` | 相同（對應 K8s replicas） |
| 環境變數 | `env:` | 相同（注入到 K8s container env） |
| 服務綁定 | `services:` | 尚未支援 |
| Health Check | `health-check-type:` | 使用 K8s 預設 |

### 附錄 E：相關資源連結

- **MicroFoundry**
  - GitHub: [https://github.com/microfoundry](https://github.com/microfoundry)

- **Spring PetClinic Microservices**
  - GitHub: [https://github.com/spring-petclinic/spring-petclinic-microservices](https://github.com/spring-petclinic/spring-petclinic-microservices)
  - Docker Hub: [https://hub.docker.com/u/springcommunity](https://hub.docker.com/u/springcommunity)

- **Kubernetes 工具**
  - Kind: [https://kind.sigs.k8s.io/](https://kind.sigs.k8s.io/)
  - kubectl: [https://kubernetes.io/docs/reference/kubectl/](https://kubernetes.io/docs/reference/kubectl/)
  - Helm: [https://helm.sh/](https://helm.sh/)

- **Spring Cloud 元件**
  - Spring Cloud Config: [https://spring.io/projects/spring-cloud-config](https://spring.io/projects/spring-cloud-config)
  - Spring Cloud Netflix (Eureka): [https://spring.io/projects/spring-cloud-netflix](https://spring.io/projects/spring-cloud-netflix)
  - Spring Cloud Gateway: [https://spring.io/projects/spring-cloud-gateway](https://spring.io/projects/spring-cloud-gateway)
  - Spring Boot Admin: [https://github.com/codecentric/spring-boot-admin](https://github.com/codecentric/spring-boot-admin)

- **nginx Ingress Controller**
  - 文件: [https://kubernetes.github.io/ingress-nginx/](https://kubernetes.github.io/ingress-nginx/)
  - Kind 安裝方式: [https://kind.sigs.k8s.io/docs/user/ingress/](https://kind.sigs.k8s.io/docs/user/ingress/)

---

> **恭喜完成教學！** 你已經成功使用 MicroFoundry 將 Spring PetClinic 微服務部署到本機 Kubernetes 叢集。透過 `mf push` 的簡潔體驗，你不需要手動撰寫 Kubernetes YAML 檔案，即可完成 Deployment、Service 和 Ingress 的建立與管理。

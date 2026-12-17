# 更新日志

## v1.0.0 — 2026-12-17

首个版本，面向阿里云 / 腾讯云轻量服务器与 ECS/CVM：

- `setup.sh` 交互菜单入口
- `scripts/install-docker.sh`：Docker Engine + Compose 插件安装（Ubuntu/Debian、CentOS/RHEL 系）
- `scripts/deploy-nginx-static.sh`：nginx 静态站 vhost 一键创建
- `scripts/deploy-static-site.sh`：目录 / 压缩包 / git 发布静态站，自动备份旧版
- `scripts/deploy-wordpress.sh`：Docker Compose 部署 WordPress + MariaDB，可选 nginx 反代
- `scripts/server-bench.sh`：服务器体检与轻量测速，附选型参考
- 全部脚本支持 `--help`；变更类脚本支持 `--dry-run` 与 `-y`

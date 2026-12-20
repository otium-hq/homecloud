# ISO 📜

![](https://img.shields.io/gitlab/pipeline-status/otium-hq/iso?branch=main&logo=gitlab)
![](https://img.shields.io/badge/ansible-gray?logo=ansible)

## 📖 About

Ansible for the two OTIUM servers: the tower runs the home, media and life services, the DGX Spark runs the models and the OpenClaw gateway. Versions live in `cfg.yml`, secret names in `template-secrets.env`. See the [system](../otium/readme.md).

## Diagrams

```plantuml
rectangle "tower.<domain>" as tower #line.dashed {
    rectangle caddy
    rectangle home_assistant
    rectangle music_assistant
    queue snapserver
    rectangle speech
    collections media
    collections acquire
    rectangle wger
    rectangle open_wearables
    database garage
    collections life
}

rectangle "spark.<domain>" as spark #line.dashed {
    person ollama
    rectangle openclaw_gateway
    rectangle comfyui
}

rectangle playbooks #line.dashed {
    rectangle main.yml
    rectangle cfg.yml
}

main.yml -u-> tower: ssh
main.yml -u-> spark: ssh
cfg.yml -r- main.yml
```

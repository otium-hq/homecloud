# ISO 📜

![](https://img.shields.io/gitlab/pipeline-status/otium-hq/iso?branch=main&logo=gitlab)
![](https://img.shields.io/badge/ansible-gray?logo=ansible)

## 📖 About

Ansible for the OTIUM home server (the tower): home, media and life services, the OpenClaw gateway and ComfyUI. The models run on the DGX Spark, set up with NVIDIA's own guides. Versions live in `cfg.yml`, secret names in `template-secrets.env`. See the [system](../otium/readme.md).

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
    collections life
    rectangle openclaw_gateway
    rectangle comfyui
}

rectangle playbooks #line.dashed {
    rectangle main.yml
    rectangle cfg.yml
}

main.yml -u-> tower: ssh
cfg.yml -r- main.yml
```

# Домашнее задание к занятию «Установка Kubernetes - Викторов Михаил»

### Задание 1. Установить кластер k8s с 1 master node

1. Подготовка работы кластера из 5 нод: 1 мастер и 4 рабочие ноды.
2. В качестве CRI — containerd.
3. Запуск etcd производить на мастере.
4. Способ установки выбрать самостоятельно.

## Дополнительные задания (со звёздочкой)

**Настоятельно рекомендуем выполнять все задания под звёздочкой.** Их выполнение поможет глубже разобраться в материале.   
Задания под звёздочкой необязательные к выполнению и не повлияют на получение зачёта по этому домашнему заданию. 

------
### Задание 2*. Установить HA кластер

1. Установить кластер в режиме HA.
2. Использовать нечётное количество Master-node.
3. Для cluster ip использовать keepalived или другой способ.

------

## Задание 1. Установить кластер k8s с 1 master node

Выбрал kubeadm. Кластер создан в учебном каталоге `netology/default` на отдельных ВМ. На нодах Ubuntu 20.04.6 LTS, Kubernetes `v1.36.8` и CRI containerd `1.7.24`. etcd работает в виде статического пода на мастере. Flannel использует сеть Подов `10.244.0.0/16`. [Документация kubeadm](https://kubernetes.io/docs/setup/production-environment/tools/kubeadm/create-cluster-kubeadm/)

- [Подготовка Ubuntu и установка пакетов](prepare-node.sh).
- [Конфигурация kubeadm init](manifests/kubeadm-init.yaml).
- [Конфигурация HAProxy для первого этапа](manifests/haproxy-single.cfg).
- [Манифест Flannel v0.28.11](https://github.com/flannel-io/flannel/releases/download/v0.28.11/kube-flannel.yml).
- [Deployment, Service и Job для проверки сети](manifests/smoke-test.yaml).

На нодах отключил swap, включил IP forwarding и настроил `SystemdCgroup` в containerd. Для Kubernetes 1.36 явно задал `failCgroupV1: false` и перевёл проверку `SystemVerification` в предупреждение на этапах `init` и `join`. [Документация Kubernetes о проверках cgroups v1](https://v1-36.docs.kubernetes.io/docs/tasks/administer-cluster/kubeadm/kubeadm-upgrade/)

HAProxy на каждой ноде принимает локальные подключения к `api.kubeadm.netology.test:16443` и на первом этапе передаёт их единственному мастеру `netology-kadm-2:6443`. Для подключения рабочих нод создал команду `kubeadm token create --print-join-command`.

### Проверенный результат

На первом этапе `kubectl get nodes -o wide` показал **один мастер и четыре рабочие ноды**. Все пять нод были в `Ready`. У каждой 2 vCPU и 2 GiB ОЗУ.

| Нода | Роль на первом этапе | Зона | Доля vCPU | Диск |
| --- | --- | --- | ---: | ---: |
| `netology-kadm-1` | Рабочая | `ru-central1-e` | 20% | 5 GiB SSD |
| `netology-kadm-2` | Control plane и etcd | `ru-central1-e` | 50% | 15 GiB HDD |
| `netology-kadm-3` | Рабочая | `ru-central1-a` | 50% | 5 GiB HDD |
| `netology-kadm-4` | Рабочая, прерываемая ВМ | `ru-central1-e` | 20% | 5 GiB HDD |
| `netology-kadm-5` | Рабочая, прерываемая ВМ | `ru-central1-a` | 50% | 15 GiB HDD |

![kubectl get nodes на первом этапе, CRI containerd и один участник etcd](shots/01-nodes.png)

Flannel запустился на всех пяти нодах, CoreDNS работает. Две реплики nginx находятся на разных рабочих нодах.

![Проверка Flannel, CoreDNS и HTTP-запроса через Service](shots/02-network-check.png)

## Задание 2*. Установить HA кластер

На тех же пяти ВМ после первого этапа перевёл `netology-kadm-1` и `netology-kadm-3` из рабочих нод в control plane. Для этого освободил их от подов, сбросил конфигурацию kubeadm и подключил их командой `kubeadm join --control-plane`. `kubeadm init phase upload-certs --upload-certs` временно предоставил сертификаты для присоединения новых мастеров. [Документация kubeadm о высокодоступном кластере](https://kubernetes.io/docs/setup/production-environment/tools/kubeadm/high-availability/)

В итоговом кластере **три мастера со stacked etcd и две рабочие ноды**. На каждом мастере работают API server и участник etcd. `etcdctl member list` показал трех участников, а `etcdctl endpoint health --cluster` подтвердил доступность всех трёх.

Внутренний адрес API - `10.131.0.50:16443`. Внутренний сетевой балансировщик Yandex Cloud принимает TCP-соединения и передаёт их HAProxy на мастерах. HAProxy проверяет доступность трёх API server на порту `6443` и отправляет соединения на работающий экземпляр. [Документация Yandex Cloud о проверках состояния балансировщика](https://yandex.cloud/ru/docs/network-load-balancer/concepts/health-check)

[Конфигурация HAProxy для трёх мастеров](manifests/haproxy-ha.cfg). [Настройка systemd для восстановления записи API перед запуском kubelet](manifests/kubelet-api-hosts.conf).

![kubectl get nodes, три экземпляра API server и три здоровых участника etcd](shots/03-ha.png)

Для проверки остановил ВМ `netology-kadm-2`. Балансировщик пометил её как `UNHEALTHY`. Через тот же внутренний адрес `kubectl` получил ответ `ok` от `/readyz` и список нод. Два оставшихся участника etcd отвечали. Через API удалось создать, прочитать и удалить тестовый ConfigMap. Затем запустил ВМ повторно и проверил, что все пять нод снова в `Ready`, а все три цели балансировщика в `HEALTHY`.

![Проверка API и etcd при остановке одного мастера и восстановление ноды](shots/04-failover.png)

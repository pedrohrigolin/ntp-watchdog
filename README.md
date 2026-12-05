# ntp-watchdog

> **Language / Idioma:** [English](README.en.md) | **[🟢 Português]**

> **Nota:** este projeto foi desenvolvido com a ajuda do Claude (IA). Eu apenas revisei o código e testei na box **MXQ PRO 4K (Allwinner H3)**, com **kernel 3.4**, **Armbian 5.75** (**Ubuntu Xenial 16.04**). Revise antes de usar em produção.

Serviço de sincronização NTP robusto para sistemas com kernel 3.4 (Allwinner H3 / Armbian).  
Substitui o `systemd-timesyncd`, que não funciona corretamente nesse kernel, utilizando `ntpdate` com detecção automática de reconexão de rede.

---

## Por que este script?

O `systemd-timesyncd` é incompatível com o kernel 3.4. Soluções baseadas em `if-up.d` só disparam no momento da conexão — se a internet cair e voltar, a hora não é resincronizada. Este serviço monitora continuamente a conectividade e dispara a sincronização sempre que a rede transitar de *offline* para *online*.

---

## Requisitos

- Armbian (Ubuntu/Debian) com kernel 3.4
- `ntpdate` instalado (`apt install ntpdate`)
- `fake-hwclock` instalado (`apt install fake-hwclock`) — recomendado
- `systemd` disponível (padrão no Armbian)

---

## Arquivos

```
ntp-watchdog.sh       # Script principal
ntp-watchdog.service  # Unit file do systemd
install.sh            # Instalador automatizado
```

---

## ⚠️ Pré-requisito: Sincronizar data e hora

Antes de executar o `install.sh`, **a data e hora devem estar corretas**. O `apt` rejeita pacotes se o relógio estiver desincronizado (problema comum em sistemas sem bateria de relógio).

### Verificar data/hora atual
```sh
date
```

### Sincronizar data e hora manualmente (se necessário)

**Opção 1: Usando `date` (formato: MMDDhhmmYYYY)**
```sh
# Exemplo: 15 de março de 2026 às 14:30
date 031514302026
```

**Opção 2: Usando `timedatectl` (mais legível)**
```sh
# Primeiro, desativar sincronização automática de NTP para conseguir setar manualmente
timedatectl set-ntp false

# Agora é possível definir a data e hora manualmente
timedatectl set-time "2026-03-15 14:30:00"
```

### Sincronizar via NTP (se houver internet)
```sh
ntpdate 200.160.7.186
```

Após sincronizar, verifique novamente com `date` e prossiga para a instalação.

---

## Instalação rápida

```sh
# 1. Copiar os arquivos para a box (exemplo via scp)
scp ntp-watchdog.sh ntp-watchdog.service install.sh root@<IP_DA_BOX>:/tmp/

# 2. Na box, executar o instalador como root
cd /tmp
chmod +x install.sh
sh install.sh
```

O instalador realiza automaticamente:

- Copia `ntp-watchdog.sh` para `/usr/local/bin/ntp-watchdog`
- Instala a unit em `/etc/systemd/system/ntp-watchdog.service`
- Instala `ntpdate`, `fake-hwclock` e `iputils-ping` caso estejam ausentes
- Desativa o `systemd-timesyncd` (conflita com o `ntpdate` no kernel 3.4)
- Recarrega o systemd, habilita o serviço no boot e o (re)inicia

---

## Instalação manual (passo a passo)

Caso prefira não usar o instalador:

```sh
# Copiar e dar permissão ao script
cp ntp-watchdog.sh /usr/local/bin/ntp-watchdog
chmod 755 /usr/local/bin/ntp-watchdog

# Instalar a unit do systemd
cp ntp-watchdog.service /etc/systemd/system/ntp-watchdog.service
chmod 644 /etc/systemd/system/ntp-watchdog.service

# Desativar systemd-timesyncd (conflita com ntpdate no kernel 3.4)
systemctl stop systemd-timesyncd
systemctl disable systemd-timesyncd

# Habilitar e iniciar
systemctl daemon-reload
systemctl enable ntp-watchdog
systemctl restart ntp-watchdog
```

---

## Gerenciamento do serviço

```sh
# Verificar status
systemctl status ntp-watchdog

# Acompanhar logs em tempo real
journalctl -u ntp-watchdog -f

# Ver histórico de sincronizações
journalctl -u ntp-watchdog --no-pager | grep "Time synced"

# Parar o serviço
systemctl stop ntp-watchdog

# Desativar do boot (sem remover)
systemctl disable ntp-watchdog

# Reativar
systemctl enable ntp-watchdog
systemctl start ntp-watchdog
```

---

## Como funciona

O script executa um loop a cada 20 segundos:

1. Testa conectividade via `ping -c 1 -W 2` nos servidores `pool.ntp.br` (`a.st1`, `b.st1`, `c.st1`)
2. Se detectar transição **offline → online**, dispara `ntpdate`
3. Em caso de falha, realiza até 3 tentativas com 5s de intervalo, rotacionando entre os servidores
4. Se todas as tentativas falharem com a rede online, tenta novamente após 5 minutos (`FAIL_RETRY_INTERVAL`)
5. Com a rede sempre online, ressincroniza periodicamente a cada 6 horas (`RESYNC_INTERVAL`), corrigindo a deriva do relógio
6. Após sincronização bem-sucedida, salva a hora no `fake-hwclock` para persistência no próximo boot
7. Registra todas as operações na saída padrão, capturada pelo `journal` do systemd (`journalctl -u ntp-watchdog`)

> **Limitações:** a detecção de rede usa `ping` (ICMP) a cada `INTERVAL` segundos. Uma queda mais curta que esse intervalo pode passar despercebida (o resync periódico cobre esse caso), e redes que bloqueiam ICMP mas permitem NTP (UDP 123) não são suportadas.

O processo fica 99% do tempo bloqueado no `sleep` — impacto em CPU e RAM é desprezível.

---

## Configuração

As variáveis de configuração ficam no topo do script `/usr/local/bin/ntp-watchdog`:

| Variável | Padrão | Descrição |
|---|---|---|
| `NTP_SERVERS` | IPs do `pool.ntp.br` | Lista de servidores NTP (um por linha) |
| `INTERVAL` | `20` | Segundos entre verificações de conectividade |
| `RETRY_MAX` | `3` | Tentativas de `ntpdate` por transição |
| `RETRY_DELAY` | `5` | Segundos entre tentativas |
| `RESYNC_INTERVAL` | `21600` | Segundos entre ressincronizações periódicas com a rede online (6h) |
| `FAIL_RETRY_INTERVAL` | `300` | Segundos até nova tentativa após uma sincronização que falhou |

Após editar o script, reinicie o serviço:

```sh
systemctl restart ntp-watchdog
```

---

## Timezone

O script é agnóstico de timezone. O `ntpdate` sincroniza o relógio do kernel em UTC; o sistema operacional aplica o timezone definido em `/etc/localtime` na exibição. Para alterar o timezone:

```sh
timedatectl set-timezone America/Sao_Paulo
```

Os logs do serviço refletem automaticamente o timezone ativo do sistema.

---

## Desinstalação

```sh
systemctl stop ntp-watchdog
systemctl disable ntp-watchdog
rm /etc/systemd/system/ntp-watchdog.service
rm /usr/local/bin/ntp-watchdog
systemctl daemon-reload

# Reativar o systemd-timesyncd (opcional)
systemctl enable systemd-timesyncd
systemctl start systemd-timesyncd
```

---

## Servidores NTP utilizados

| Hostname | IP | Operador |
|---|---|---|
| `a.st1.ntp.br` | `200.160.7.186` | NIC.br |
| `b.st1.ntp.br` | `200.189.40.8` | RNP |
| `c.st1.ntp.br` | `201.49.148.135` | Telemar |

Para atualizar os IPs, consulte [ntp.br](https://ntp.br/guia-linux.php) e edite a variável `NTP_SERVERS` no script.

---

## Licença e contribuições

Copyright © 2026 Pedro Rigolin

Este programa é software livre: você pode redistribuí-lo e/ou modificá-lo sob os termos da [GNU General Public License](LICENSE), versão 2 ou (a seu critério) qualquer versão posterior, publicada pela Free Software Foundation. Ele é distribuído **sem nenhuma garantia**, sem sequer a garantia implícita de comercialização ou adequação a um propósito específico.

Uso gratuito é livre para qualquer pessoa. Se você distribuir uma versão modificada, ela também deve ser licenciada sob a GPL, com o código-fonte disponível.

Contribuições são bem-vindas: abra uma *issue* ou um *pull request*. Ao contribuir, você concorda que sua contribuição será licenciada sob a mesma licença.

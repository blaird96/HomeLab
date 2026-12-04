# UPS shutdown with NUT

The APC BE600M1's USB data cable plugs into **pve01**. pve01 runs the NUT
server; OPNsense (fw01) watches it over the network with the `os-nut` plugin.
When the battery runs low, both shut down cleanly. Proxmox shuts its guests
down first as part of its own shutdown.

## On pve01

```bash
apt-get install -y nut
cp nut.conf ups.conf upsd.conf upsd.users upsmon.conf /etc/nut/
chown root:nut /etc/nut/*.conf /etc/nut/upsd.users
chmod 640 /etc/nut/upsd.users /etc/nut/upsmon.conf
# Replace both CHANGE_ME passwords in upsd.users and upsmon.conf first.
systemctl restart nut-server nut-monitor
upsc apc@localhost            # should print battery.charge, ups.status OL, ...
```

If `upsc` can't find the UPS, run `nut-scanner -U` and check that the USB
cable is the one APC shipped (a charging-only cable won't work).

## On fw01 (OPNsense)

1. System > Firmware > Plugins, install **os-nut**.
2. Services > Nut > Configuration: enable, mode **netclient**.
3. Netclient: IP `10.10.10.10`, user `opnsense`, password from `upsd.users`.

## Test without pulling the plug

```bash
upsmon -c fsd    # forces a shutdown of every NUT client. Only do this when
                 # you're ready for everything to power off.
```

A gentler test: unplug the UPS from the wall for a minute and watch
`upsc apc@localhost ups.status` change from `OL` to `OB DISCHRG`.

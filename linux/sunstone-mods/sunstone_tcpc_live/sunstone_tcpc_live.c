// SPDX-License-Identifier: GPL-2.0
/*
 * Lab module: describe the Type-C port controller on a running kernel, before it goes into
 * mt8188-amazon-sunstone.dts. HUSB311 (TCPCI, VID 0x2e99 PID 0x0311) at 0x4e on
 * i2c@11e01000 (the vendor DT's i2c4; LK leaves pins 63/64 in their I2C function), ALERT on
 * GPIO0. Sink only, 5 V: no VBUS is ever sourced, and the connector has no port graph, so the
 * USB controller (still a fixed peripheral) is not touched.
 *
 *	&i2c4 {				// /soc/i2c@11e01000
 *		clock-frequency = <1000000>;
 *		status = "okay";
 *		tcpc@4e {
 *			compatible = "hynetek,husb311";
 *			reg = <0x4e>;
 *			interrupts-extended = <&pio 0 IRQ_TYPE_LEVEL_LOW>;
 *			connector {
 *				compatible = "usb-c-connector";
 *				label = "USB-C";
 *				data-role = "dual";
 *				power-role = "sink";
 *				sink-pdos = <PDO_FIXED(5000, 3000, PDO_FIXED_USB_COMM)>;
 *				op-sink-microwatt = <15000000>;
 *			};
 *		};
 *	};
 *
 * Unloading reverts the changeset, which removes the adapter and the port. Test only.
 */
#include <dt-bindings/interrupt-controller/irq.h>
#include <linux/module.h>
#include <linux/of.h>

#define BUS_PATH	"/soc/i2c@11e01000"
/* PDO_FIXED(5000 mV, 3000 mA, PDO_FIXED_USB_COMM) */
#define SINK_PDO_5V_3A	((1u << 26) | ((5000 / 50) << 10) | (3000 / 10))

static struct of_changeset cs;

static int __init sunstone_tcpc_live_init(void)
{
	struct device_node *bus, *pio, *tcpc, *conn;
	u32 irq[3], pdo = SINK_PDO_5V_3A;
	int ret;

	pio = of_find_compatible_node(NULL, NULL, "mediatek,mt8188-pinctrl");
	if (!pio || !pio->phandle) {
		of_node_put(pio);
		return -ENODEV;
	}
	irq[0] = pio->phandle;
	irq[1] = 0;
	irq[2] = IRQ_TYPE_LEVEL_LOW;
	of_node_put(pio);

	bus = of_find_node_by_path(BUS_PATH);
	if (!bus)
		return -ENODEV;
	if (of_device_is_available(bus)) {
		of_node_put(bus);
		return -EBUSY;
	}

	of_changeset_init(&cs);
	tcpc = of_changeset_create_node(&cs, bus, "tcpc@4e");
	conn = tcpc ? of_changeset_create_node(&cs, tcpc, "connector") : NULL;
	ret = conn ? 0 : -ENOMEM;
	if (!ret)
		ret = of_changeset_add_prop_string(&cs, tcpc, "compatible", "hynetek,husb311");
	if (!ret)
		ret = of_changeset_add_prop_u32(&cs, tcpc, "reg", 0x4e);
	if (!ret)
		ret = of_changeset_add_prop_u32_array(&cs, tcpc, "interrupts-extended", irq, 3);
	if (!ret)
		ret = of_changeset_add_prop_string(&cs, conn, "compatible", "usb-c-connector");
	if (!ret)
		ret = of_changeset_add_prop_string(&cs, conn, "label", "USB-C");
	if (!ret)
		ret = of_changeset_add_prop_string(&cs, conn, "data-role", "dual");
	if (!ret)
		ret = of_changeset_add_prop_string(&cs, conn, "power-role", "sink");
	if (!ret)
		ret = of_changeset_add_prop_u32_array(&cs, conn, "sink-pdos", &pdo, 1);
	if (!ret)
		ret = of_changeset_add_prop_u32(&cs, conn, "op-sink-microwatt", 15000000);
	if (!ret)
		ret = of_changeset_add_prop_u32(&cs, bus, "clock-frequency", 1000000);
	if (!ret)
		ret = of_changeset_update_prop_string(&cs, bus, "status", "okay");
	if (!ret)
		ret = of_changeset_apply(&cs);
	of_node_put(bus);
	if (ret) {
		of_changeset_destroy(&cs);
		return ret;
	}
	pr_info("sunstone_tcpc_live: %s enabled with tcpc@4e\n", BUS_PATH);
	return 0;
}

static void __exit sunstone_tcpc_live_exit(void)
{
	of_changeset_revert(&cs);
	of_changeset_destroy(&cs);
}

module_init(sunstone_tcpc_live_init);
module_exit(sunstone_tcpc_live_exit);
MODULE_LICENSE("GPL");
MODULE_DESCRIPTION("sunstone lab: describe the HUSB311 Type-C port controller at runtime");

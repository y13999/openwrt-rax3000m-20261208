'use strict';
'require view';
'require form';
'require uci';

return view.extend({
	load: function() {
		return uci.load('firewall');
	},

	render: function() {
		var m = new form.Map('firewall', _('硬件加速'),
			_('使用 MediaTek PPE/WED 硬件卸载（nftables flowtable）加速路由与 NAT 转发。' +
			  '与 QoS/SQM、DAED 透明代理等可能不完全兼容，可按需切换或关闭。'));

		var s = m.section(form.TypedSection, 'defaults', _('流量卸载设置'));
		s.anonymous = true;
		s.addremove = false;

		var o = s.option(form.ListValue, 'offloading_type', _('流量卸载模式'));
		o.value('0', _('关闭'));
		o.value('1', _('软件流量卸载（CPU 转发加速）'));
		o.value('2', _('硬件流量卸载（PPE/WED 硬件加速）'));
		o.default = '2';
		o.rmempty = false;
		o.cfgvalue = function(section_id) {
			var flow_offloading = uci.get('firewall', section_id, 'flow_offloading');
			var flow_offloading_hw = uci.get('firewall', section_id, 'flow_offloading_hw');
			return (flow_offloading === '1')
				? (flow_offloading_hw === '1' ? '2' : '1')
				: '0';
		};
		o.write = function(section_id, value) {
			uci.set('firewall', section_id, 'flow_offloading', value === '0' ? null : '1');
			uci.set('firewall', section_id, 'flow_offloading_hw', value === '2' ? '1' : null);
		};

		var h = s.option(form.DummyValue, '_hwaccel_help', _('说明'));
		h.cfgvalue = function() {
			return _('保存并应用后防火墙会自动重载。SSH 中可执行 nft list flowtable inet fw4 查看流表（出现 flags offload 表示硬件卸载已生效）。');
		};

		return m.render();
	}
});

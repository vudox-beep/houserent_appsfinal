import 'package:flutter/material.dart';
import '../../services/api_service.dart';

class AgencyTeamScreen extends StatefulWidget {
  const AgencyTeamScreen({super.key});

  @override
  State<AgencyTeamScreen> createState() => _AgencyTeamScreenState();
}

class _AgencyTeamScreenState extends State<AgencyTeamScreen>
    with SingleTickerProviderStateMixin {
  static const Color _brown = Color(0xFF5A3D31);
  static const Color _gold = Color(0xFFFFC107);

  late TabController _tabController;
  bool _loading = true;
  String? _error;

  bool _isAgencyOwner = true;
  bool _hasAgency = true;
  Map<String, dynamic> _agency = {};
  Map<String, dynamic> _summary = {};
  List<Map<String, dynamic>> _agents = [];
  List<Map<String, dynamic>> _properties = [];
  List<Map<String, dynamic>> _commissions = [];

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 3, vsync: this);
    _loadOverview();
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _loadOverview() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await ApiService.fetchAgencyTeamOverview();
      if (!mounted) return;
      if (res['status'] == 'success') {
        setState(() {
          _isAgencyOwner = res['is_agency_owner'] == true;
          _hasAgency = res['has_agency'] != false;
          _agency = Map<String, dynamic>.from(res['agency'] ?? {});
          _summary = Map<String, dynamic>.from(res['summary'] ?? {});
          _agents = (res['agents'] as List? ?? [])
              .map((e) => Map<String, dynamic>.from(e as Map))
              .toList();
          _properties = (res['properties'] as List? ?? [])
              .map((e) => Map<String, dynamic>.from(e as Map))
              .toList();
          _commissions = (res['commissions'] as List? ?? [])
              .map((e) => Map<String, dynamic>.from(e as Map))
              .toList();
          _loading = false;
        });
      } else {
        setState(() {
          _error = (res['message'] ?? 'Failed to load agency team').toString();
          _loading = false;
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Network error. Please check your connection and try again.';
        _loading = false;
      });
    }
  }

  void _showSnack(String msg, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: isError ? Colors.red.shade700 : Colors.green.shade700,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  // ===========================================================================
  // DIALOG: REGISTER AGENT UNDER AGENCY
  // ===========================================================================
  Future<void> _openAddAgentSheet() async {
    final nameCtrl = TextEditingController();
    final emailCtrl = TextEditingController();
    final phoneCtrl = TextEditingController();
    final roleCtrl = TextEditingController(text: 'Leasing Agent');
    final rateCtrl = TextEditingController(text: '10');
    bool submitting = false;

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        final isDark = Theme.of(ctx).brightness == Brightness.dark;
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            return Padding(
              padding: EdgeInsets.fromLTRB(
                20,
                16,
                20,
                MediaQuery.of(ctx).viewInsets.bottom + 20,
              ),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Center(
                      child: Container(
                        width: 40,
                        height: 4,
                        decoration: BoxDecoration(
                          color: isDark ? Colors.white24 : Colors.black12,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      'Register Agent Under Agency',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        color: isDark ? Colors.white : _brown,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'New agents automatically receive their login credentials via email.',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: isDark ? Colors.white60 : Colors.black54,
                      ),
                    ),
                    const SizedBox(height: 14),
                    TextField(
                      controller: nameCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Full Name *',
                        border: OutlineInputBorder(),
                        prefixIcon: Icon(Icons.person_outline),
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: emailCtrl,
                      keyboardType: TextInputType.emailAddress,
                      decoration: const InputDecoration(
                        labelText: 'Email Address *',
                        border: OutlineInputBorder(),
                        prefixIcon: Icon(Icons.email_outlined),
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: phoneCtrl,
                      keyboardType: TextInputType.phone,
                      decoration: const InputDecoration(
                        labelText: 'Phone Number',
                        border: OutlineInputBorder(),
                        prefixIcon: Icon(Icons.phone_outlined),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          flex: 3,
                          child: TextField(
                            controller: roleCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Role Title',
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          flex: 2,
                          child: TextField(
                            controller: rateCtrl,
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            decoration: const InputDecoration(
                              labelText: 'Commission %',
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    SizedBox(
                      width: double.infinity,
                      height: 48,
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: _brown,
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        onPressed: submitting
                            ? null
                            : () async {
                                final name = nameCtrl.text.trim();
                                final email = emailCtrl.text.trim();
                                final rate =
                                    double.tryParse(rateCtrl.text.trim()) ?? 10;
                                if (name.isEmpty || email.isEmpty) {
                                  _showSnack(
                                    'Please enter agent name and email.',
                                    isError: true,
                                  );
                                  return;
                                }
                                setModalState(() => submitting = true);
                                try {
                                  final res = await ApiService.addAgencyAgent(
                                    name: name,
                                    email: email,
                                    phone: phoneCtrl.text.trim(),
                                    roleTitle: roleCtrl.text.trim().isEmpty
                                        ? 'Leasing Agent'
                                        : roleCtrl.text.trim(),
                                    commissionRate: rate,
                                  );
                                  if (!ctx.mounted) return;
                                  if (res['status'] == 'success') {
                                    Navigator.pop(ctx);
                                    _showSnack(
                                      (res['message'] ?? 'Agent added!')
                                          .toString(),
                                    );
                                    _loadOverview();
                                  } else {
                                    setModalState(() => submitting = false);
                                    _showSnack(
                                      (res['message'] ?? 'Could not add agent')
                                          .toString(),
                                      isError: true,
                                    );
                                  }
                                } catch (_) {
                                  if (ctx.mounted) {
                                    setModalState(() => submitting = false);
                                  }
                                  _showSnack(
                                    'Network error while adding agent.',
                                    isError: true,
                                  );
                                }
                              },
                        icon: submitting
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Icon(Icons.person_add_alt_1_rounded),
                        label: Text(
                          submitting ? 'Registering...' : 'Add Agent to Team',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  // ===========================================================================
  // DIALOG: ASSIGN PROPERTY & SHARE WITH TEAM
  // ===========================================================================
  Future<void> _openAssignPropertySheet(Map<String, dynamic> prop) async {
    int? selectedAgentId = int.tryParse(
      prop['agent_user_id']?.toString() ?? '',
    );
    bool shared = (prop['shared_with_team']?.toString() ?? '0') == '1';
    final notesCtrl = TextEditingController(
      text: (prop['assignment_notes'] ?? '').toString(),
    );
    bool saving = false;

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        final isDark = Theme.of(ctx).brightness == Brightness.dark;
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            return Padding(
              padding: EdgeInsets.fromLTRB(
                20,
                16,
                20,
                MediaQuery.of(ctx).viewInsets.bottom + 20,
              ),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Assign & Share Property',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                        color: isDark ? Colors.white : _brown,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      (prop['title'] ?? 'Property').toString(),
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: isDark ? Colors.white70 : Colors.black54,
                      ),
                    ),
                    const SizedBox(height: 14),
                    DropdownButtonFormField<int?>(
                      initialValue: _agents.any(
                        (a) =>
                            int.tryParse(a['agent_user_id'].toString()) ==
                            selectedAgentId,
                      )
                          ? selectedAgentId
                          : null,
                      decoration: const InputDecoration(
                        labelText: 'Assigned Agent',
                        border: OutlineInputBorder(),
                      ),
                      items: [
                        const DropdownMenuItem<int?>(
                          value: null,
                          child: Text('Unassigned'),
                        ),
                        ..._agents.map((a) {
                          final id =
                              int.tryParse(a['agent_user_id'].toString()) ?? 0;
                          return DropdownMenuItem<int?>(
                            value: id,
                            child: Text(
                              '${a['agent_name']} (${a['role_title'] ?? 'Agent'})',
                              overflow: TextOverflow.ellipsis,
                            ),
                          );
                        }),
                      ],
                      onChanged: (v) => setModalState(() => selectedAgentId = v),
                    ),
                    const SizedBox(height: 12),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text(
                        'Share listing with entire team',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                      subtitle: const Text(
                        'All active agency agents can view and market this listing.',
                        style: TextStyle(fontSize: 12),
                      ),
                      activeThumbColor: _brown,
                      value: shared,
                      onChanged: (v) => setModalState(() => shared = v),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: notesCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Team Notes (Optional)',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 16),
                    SizedBox(
                      width: double.infinity,
                      height: 46,
                      child: ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: _brown,
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        onPressed: saving
                            ? null
                            : () async {
                                setModalState(() => saving = true);
                                try {
                                  final propId =
                                      int.tryParse(prop['id'].toString()) ?? 0;
                                  final res =
                                      await ApiService.assignAgencyProperty(
                                    propertyId: propId,
                                    agentUserId: selectedAgentId,
                                    sharedWithTeam: shared,
                                    notes: notesCtrl.text.trim(),
                                  );
                                  if (!ctx.mounted) return;
                                  if (res['status'] == 'success') {
                                    Navigator.pop(ctx);
                                    _showSnack('Property assignment saved.');
                                    _loadOverview();
                                  } else {
                                    setModalState(() => saving = false);
                                    _showSnack(
                                      (res['message'] ?? 'Failed to save')
                                          .toString(),
                                      isError: true,
                                    );
                                  }
                                } catch (_) {
                                  if (ctx.mounted) {
                                    setModalState(() => saving = false);
                                  }
                                  _showSnack(
                                    'Network error saving assignment.',
                                    isError: true,
                                  );
                                }
                              },
                        child: Text(
                          saving ? 'Saving...' : 'Save Assignment',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  // ===========================================================================
  // DIALOG: RECORD TENANT DEAL & COMMISSION
  // ===========================================================================
  Future<void> _openRecordDealSheet() async {
    int? selectedAgentId = _agents.isNotEmpty
        ? int.tryParse(_agents.first['agent_user_id'].toString())
        : null;
    int? selectedPropertyId;
    final tenantNameCtrl = TextEditingController();
    final tenantEmailCtrl = TextEditingController();
    final amountCtrl = TextEditingController();
    final rateOverrideCtrl = TextEditingController();
    final notesCtrl = TextEditingController();
    String currency = 'ZMW';
    bool saving = false;

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        final isDark = Theme.of(ctx).brightness == Brightness.dark;
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            return Padding(
              padding: EdgeInsets.fromLTRB(
                20,
                16,
                20,
                MediaQuery.of(ctx).viewInsets.bottom + 20,
              ),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Record Tenant Attribution & Commission',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                        color: isDark ? Colors.white : _brown,
                      ),
                    ),
                    const SizedBox(height: 12),
                    if (_isAgencyOwner) ...[
                      DropdownButtonFormField<int?>(
                        initialValue: selectedAgentId,
                        decoration: const InputDecoration(
                          labelText: 'Agent Who Brought Tenant *',
                          border: OutlineInputBorder(),
                        ),
                        items: _agents.map((a) {
                          final id =
                              int.tryParse(a['agent_user_id'].toString()) ?? 0;
                          return DropdownMenuItem<int?>(
                            value: id,
                            child: Text(
                              '${a['agent_name']} (${a['commission_rate']}%)',
                              overflow: TextOverflow.ellipsis,
                            ),
                          );
                        }).toList(),
                        onChanged: (v) =>
                            setModalState(() => selectedAgentId = v),
                      ),
                      const SizedBox(height: 10),
                    ],
                    DropdownButtonFormField<int?>(
                      initialValue: selectedPropertyId,
                      decoration: const InputDecoration(
                        labelText: 'Property (Optional)',
                        border: OutlineInputBorder(),
                      ),
                      items: [
                        const DropdownMenuItem<int?>(
                          value: null,
                          child: Text('General / Unlinked Property'),
                        ),
                        ..._properties.map((p) {
                          final id = int.tryParse(p['id'].toString()) ?? 0;
                          return DropdownMenuItem<int?>(
                            value: id,
                            child: Text(
                              (p['title'] ?? 'Property').toString(),
                              overflow: TextOverflow.ellipsis,
                            ),
                          );
                        }),
                      ],
                      onChanged: (v) =>
                          setModalState(() => selectedPropertyId = v),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: tenantNameCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Tenant Full Name *',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: tenantEmailCtrl,
                      keyboardType: TextInputType.emailAddress,
                      decoration: const InputDecoration(
                        labelText: 'Tenant Email (links account if registered)',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          flex: 3,
                          child: TextField(
                            controller: amountCtrl,
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            decoration: const InputDecoration(
                              labelText: 'Deal / Rent Amount *',
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          flex: 2,
                          child: DropdownButtonFormField<String>(
                            initialValue: currency,
                            decoration: const InputDecoration(
                              labelText: 'Currency',
                              border: OutlineInputBorder(),
                            ),
                            items: const ['ZMW', 'USD', 'ZAR', 'KES']
                                .map(
                                  (c) => DropdownMenuItem(
                                    value: c,
                                    child: Text(c),
                                  ),
                                )
                                .toList(),
                            onChanged: (v) =>
                                setModalState(() => currency = v ?? 'ZMW'),
                          ),
                        ),
                      ],
                    ),
                    if (_isAgencyOwner) ...[
                      const SizedBox(height: 10),
                      TextField(
                        controller: rateOverrideCtrl,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: const InputDecoration(
                          labelText: 'Override Commission % (Leave blank for default)',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ],
                    const SizedBox(height: 10),
                    TextField(
                      controller: notesCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Deal Notes',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 16),
                    SizedBox(
                      width: double.infinity,
                      height: 48,
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.green.shade700,
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        onPressed: saving
                            ? null
                            : () async {
                                final amount =
                                    double.tryParse(amountCtrl.text.trim()) ??
                                        0;
                                final tName = tenantNameCtrl.text.trim();
                                final tEmail = tenantEmailCtrl.text.trim();
                                if ((selectedAgentId == null &&
                                        _isAgencyOwner) ||
                                    amount <= 0 ||
                                    (tName.isEmpty && tEmail.isEmpty)) {
                                  _showSnack(
                                    'Please fill in agent, tenant, and deal amount.',
                                    isError: true,
                                  );
                                  return;
                                }
                                setModalState(() => saving = true);
                                try {
                                  final res = await ApiService.recordAgencyDeal(
                                    agentUserId: selectedAgentId ?? 0,
                                    propertyId: selectedPropertyId,
                                    tenantName: tName,
                                    tenantEmail: tEmail,
                                    dealAmount: amount,
                                    currency: currency,
                                    commissionRate: double.tryParse(
                                      rateOverrideCtrl.text.trim(),
                                    ),
                                    notes: notesCtrl.text.trim(),
                                  );
                                  if (!ctx.mounted) return;
                                  if (res['status'] == 'success') {
                                    Navigator.pop(ctx);
                                    _showSnack(
                                      'Tenant deal & commission recorded!',
                                    );
                                    _loadOverview();
                                  } else {
                                    setModalState(() => saving = false);
                                    _showSnack(
                                      (res['message'] ?? 'Could not save deal')
                                          .toString(),
                                      isError: true,
                                    );
                                  }
                                } catch (_) {
                                  if (ctx.mounted) {
                                    setModalState(() => saving = false);
                                  }
                                  _showSnack(
                                    'Network error recording deal.',
                                    isError: true,
                                  );
                                }
                              },
                        icon: const Icon(Icons.check_circle_outline),
                        label: Text(
                          saving ? 'Recording...' : 'Record Tenant Deal',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _toggleAgentStatus(Map<String, dynamic> agent) async {
    final id = int.tryParse(agent['agent_user_id'].toString()) ?? 0;
    final nextStatus =
        (agent['status']?.toString() ?? 'active') == 'active'
            ? 'suspended'
            : 'active';
    try {
      final res = await ApiService.updateAgencyAgent(
        agentUserId: id,
        status: nextStatus,
      );
      if (res['status'] == 'success') {
        _showSnack('Agent marked $nextStatus.');
        _loadOverview();
      } else {
        _showSnack((res['message'] ?? 'Update failed').toString(), isError: true);
      }
    } catch (_) {
      _showSnack('Network error updating agent.', isError: true);
    }
  }

  Future<void> _advanceCommissionStatus(Map<String, dynamic> comm) async {
    final id = int.tryParse(comm['id'].toString()) ?? 0;
    final cur = (comm['status'] ?? 'pending').toString();
    final next = cur == 'pending' ? 'approved' : 'paid';
    try {
      final res = await ApiService.updateAgencyCommissionStatus(
        commissionId: id,
        status: next,
      );
      if (res['status'] == 'success') {
        _showSnack('Commission marked as ${next.toUpperCase()}.');
        _loadOverview();
      } else {
        _showSnack((res['message'] ?? 'Update failed').toString(), isError: true);
      }
    } catch (_) {
      _showSnack('Network error updating commission.', isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark ? const Color(0xFF0F1117) : Colors.white;
    final cardBg = isDark ? const Color(0xFF181B22) : const Color(0xFFFAF8F6);
    final border = isDark ? Colors.white12 : const Color(0xFFEAE3DC);

    return Scaffold(
      backgroundColor: bg,
      appBar: AppBar(
        backgroundColor: isDark ? const Color(0xFF181B22) : _brown,
        foregroundColor: Colors.white,
        elevation: 0,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Agent Team Management',
              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17),
            ),
            if ((_agency['name'] ?? '').toString().isNotEmpty)
              Text(
                _agency['name'].toString(),
                style: const TextStyle(fontSize: 11.5, color: Colors.white70),
              ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: _loadOverview,
          ),
        ],
        bottom: TabBar(
          controller: _tabController,
          indicatorColor: _gold,
          labelColor: _gold,
          unselectedLabelColor: Colors.white70,
          labelStyle: const TextStyle(
            fontWeight: FontWeight.w700,
            fontSize: 12.5,
          ),
          tabs: [
            Tab(text: 'Agents (${_agents.length})'),
            Tab(text: 'Listings (${_properties.length})'),
            Tab(text: 'Deals (${_commissions.length})'),
          ],
        ),
      ),
      floatingActionButton: _loading || !_hasAgency
          ? null
          : FloatingActionButton.extended(
              backgroundColor: _brown,
              foregroundColor: Colors.white,
              onPressed: () {
                if (_tabController.index == 2) {
                  if (_agents.isEmpty && _isAgencyOwner) {
                    _showSnack('Register an agent first.', isError: true);
                    return;
                  }
                  _openRecordDealSheet();
                } else if (_isAgencyOwner) {
                  _openAddAgentSheet();
                } else {
                  _openRecordDealSheet();
                }
              },
              icon: Icon(
                _tabController.index == 2 || !_isAgencyOwner
                    ? Icons.add_chart_rounded
                    : Icons.person_add_alt_1_rounded,
              ),
              label: Text(
                _tabController.index == 2 || !_isAgencyOwner
                    ? 'Record Deal'
                    : 'Add Agent',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.cloud_off_rounded,
                          size: 48,
                          color: Colors.grey,
                        ),
                        const SizedBox(height: 12),
                        Text(_error!, textAlign: TextAlign.center),
                        const SizedBox(height: 14),
                        ElevatedButton(
                          onPressed: _loadOverview,
                          child: const Text('Retry'),
                        ),
                      ],
                    ),
                  ),
                )
              : !_hasAgency
                  ? const Center(
                      child: Padding(
                        padding: EdgeInsets.all(24),
                        child: Text(
                          'You are not currently assigned to an agency team. Ask your agency owner to add your email under Agent Team Management.',
                          textAlign: TextAlign.center,
                        ),
                      ),
                    )
                  : Column(
                      children: [
                        _buildSummaryStrip(isDark, cardBg, border),
                        Expanded(
                          child: TabBarView(
                            controller: _tabController,
                            children: [
                              _buildAgentsTab(isDark, cardBg, border),
                              _buildListingsTab(isDark, cardBg, border),
                              _buildCommissionsTab(isDark, cardBg, border),
                            ],
                          ),
                        ),
                      ],
                    ),
    );
  }

  Widget _buildSummaryStrip(bool isDark, Color cardBg, Color border) {
    final activeAgents = _summary['active_agents'] ?? 0;
    final shared = _summary['shared_listings'] ?? 0;
    final tenants = _summary['tenants_brought'] ?? 0;
    final pending = (_summary['pending_commission'] ?? 0).toString();

    return Container(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
      child: Row(
        children: [
          _kpiTile('Agents', '$activeAgents', Icons.groups_rounded, Colors.indigo, isDark, cardBg, border),
          const SizedBox(width: 8),
          _kpiTile('Shared', '$shared', Icons.share_rounded, Colors.teal, isDark, cardBg, border),
          const SizedBox(width: 8),
          _kpiTile('Tenants', '$tenants', Icons.person_pin_rounded, Colors.green, isDark, cardBg, border),
          const SizedBox(width: 8),
          _kpiTile('Pending', 'K$pending', Icons.payments_rounded, Colors.orange, isDark, cardBg, border),
        ],
      ),
    );
  }

  Widget _kpiTile(
    String label,
    String value,
    IconData icon,
    Color color,
    bool isDark,
    Color cardBg,
    Color border,
  ) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
        decoration: BoxDecoration(
          color: cardBg,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: border),
        ),
        child: Column(
          children: [
            Icon(icon, size: 17, color: color),
            const SizedBox(height: 4),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                value,
                style: TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 14,
                  color: isDark ? Colors.white : Colors.black87,
                ),
              ),
            ),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 10.5,
                color: isDark ? Colors.white60 : Colors.black54,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAgentsTab(bool isDark, Color cardBg, Color border) {
    if (_agents.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            'No agents registered yet.\nTap "Add Agent" to invite team members under your agency.',
            textAlign: TextAlign.center,
            style: TextStyle(color: isDark ? Colors.white60 : Colors.black54),
          ),
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: _loadOverview,
      child: ListView.separated(
        padding: const EdgeInsets.fromLTRB(14, 8, 14, 90),
        itemCount: _agents.length,
        separatorBuilder: (_, __) => const SizedBox(height: 10),
        itemBuilder: (_, i) {
          final ag = _agents[i];
          final active = (ag['status'] ?? 'active') == 'active';
          return Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: cardBg,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    CircleAvatar(
                      backgroundColor: _brown.withValues(alpha: 0.14),
                      foregroundColor: isDark ? _gold : _brown,
                      child: Text(
                        ((ag['agent_name'] ?? 'A').toString().isNotEmpty
                                ? (ag['agent_name'] ?? 'A').toString()[0]
                                : 'A')
                            .toUpperCase(),
                        style: const TextStyle(fontWeight: FontWeight.w800),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            (ag['agent_name'] ?? '').toString(),
                            style: const TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 15,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          Text(
                            '${ag['role_title'] ?? 'Agent'} · ${ag['agent_email'] ?? ''}',
                            style: TextStyle(
                              fontSize: 12,
                              color: isDark ? Colors.white60 : Colors.black54,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: (active ? Colors.green : Colors.grey)
                            .withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        active ? 'Active' : 'Suspended',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: active ? Colors.green : Colors.grey,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    _chip('Commission: ${ag['commission_rate']}%', isDark),
                    _chip('Assigned: ${ag['assigned_count'] ?? 0}', isDark),
                    _chip('Tenants: ${ag['deals_count'] ?? 0}', isDark),
                    _chip('Earned: K${ag['total_earned'] ?? 0}', isDark),
                  ],
                ),
                if (_isAgencyOwner) ...[
                  const SizedBox(height: 8),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: () => _toggleAgentStatus(ag),
                      child: Text(
                        active ? 'Suspend Agent' : 'Reactivate Agent',
                        style: TextStyle(
                          color: active ? Colors.red.shade600 : Colors.green,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildListingsTab(bool isDark, Color cardBg, Color border) {
    if (_properties.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            _isAgencyOwner
                ? 'No properties listed yet. Add properties first to assign and share them with your agents.'
                : 'No properties have been assigned or shared with you yet.',
            textAlign: TextAlign.center,
            style: TextStyle(color: isDark ? Colors.white60 : Colors.black54),
          ),
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: _loadOverview,
      child: ListView.separated(
        padding: const EdgeInsets.fromLTRB(14, 8, 14, 90),
        itemCount: _properties.length,
        separatorBuilder: (_, __) => const SizedBox(height: 10),
        itemBuilder: (_, i) {
          final p = _properties[i];
          final shared = (p['shared_with_team']?.toString() ?? '0') == '1';
          final assignedName = (p['assigned_agent_name'] ?? '').toString();
          return Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: cardBg,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        (p['title'] ?? 'Property').toString(),
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 15,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    Text(
                      '${p['currency'] ?? 'ZMW'} ${p['price'] ?? 0}',
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        color: isDark ? _gold : _brown,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  (p['location'] ?? '').toString(),
                  style: TextStyle(
                    fontSize: 12.5,
                    color: isDark ? Colors.white60 : Colors.black54,
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          _chip(
                            assignedName.isNotEmpty
                                ? 'Agent: $assignedName'
                                : 'Unassigned',
                            isDark,
                          ),
                          if (shared)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.teal.withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: const Text(
                                'Shared with Team',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: Colors.teal,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (_isAgencyOwner)
                      TextButton.icon(
                        onPressed: () => _openAssignPropertySheet(p),
                        icon: const Icon(Icons.edit_rounded, size: 16),
                        label: const Text('Assign'),
                      ),
                  ],
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildCommissionsTab(bool isDark, Color cardBg, Color border) {
    if (_commissions.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            'No tenant attributions or commissions recorded yet.\nTap "Record Deal" to track which agent brought a tenant.',
            textAlign: TextAlign.center,
            style: TextStyle(color: isDark ? Colors.white60 : Colors.black54),
          ),
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: _loadOverview,
      child: ListView.separated(
        padding: const EdgeInsets.fromLTRB(14, 8, 14, 90),
        itemCount: _commissions.length,
        separatorBuilder: (_, __) => const SizedBox(height: 10),
        itemBuilder: (_, i) {
          final c = _commissions[i];
          final status = (c['status'] ?? 'pending').toString();
          final statusColor = status == 'paid'
              ? Colors.green
              : (status == 'approved' ? Colors.blue : Colors.orange);
          return Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: cardBg,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Tenant: ${c['tenant_name'] ?? ''}',
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 14.5,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: statusColor.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        status.toUpperCase(),
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w800,
                          color: statusColor,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  'Brought by: ${c['agent_name'] ?? ''} · ${c['property_title'] ?? 'General Deal'}',
                  style: TextStyle(
                    fontSize: 12.5,
                    color: isDark ? Colors.white60 : Colors.black54,
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Commission: ${c['currency'] ?? 'ZMW'} ${c['commission_amount']} (${c['commission_rate']}% of ${c['deal_amount']})',
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 13,
                          color: Colors.green.shade700,
                        ),
                      ),
                    ),
                    if (_isAgencyOwner && status != 'paid')
                      ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: _brown,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 6,
                          ),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        onPressed: () => _advanceCommissionStatus(c),
                        child: Text(
                          status == 'pending' ? 'Approve' : 'Mark Paid',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _chip(String text, bool isDark) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: isDark ? Colors.white10 : Colors.black.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w600,
          color: isDark ? Colors.white70 : Colors.black87,
        ),
      ),
    );
  }
}

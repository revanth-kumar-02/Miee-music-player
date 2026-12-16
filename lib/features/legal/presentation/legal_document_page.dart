import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../app/theme/app_colors.dart';
import '../data/legal_content.dart';

enum LegalTab {
  privacyPolicy,
  termsOfService,
  licenses,
  about,
}

/// Dedicated, pristine full-page viewer for Miee legal documents,
/// open-source licensing notices, and version release information.
class LegalDocumentPage extends StatefulWidget {
  final LegalTab initialTab;

  const LegalDocumentPage({
    super.key,
    this.initialTab = LegalTab.privacyPolicy,
  });

  @override
  State<LegalDocumentPage> createState() => _LegalDocumentPageState();
}

class _LegalDocumentPageState extends State<LegalDocumentPage>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  final TextEditingController _licenseSearchController = TextEditingController();
  String _licenseQuery = '';
  bool _filterOnlyDirect = false;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: 4,
      vsync: this,
      initialIndex: widget.initialTab.index,
    );
    _tabController.addListener(() {
      if (!_tabController.indexIsChanging) {
        setState(() {});
      }
    });
  }

  @override
  void dispose() {
    _tabController.dispose();
    _licenseSearchController.dispose();
    super.dispose();
  }

  Future<void> _launchEmail({String subject = 'Miee Inquiry (v2.0.0)'}) async {
    final uri = Uri(
      scheme: 'mailto',
      path: LegalContent.officialEmail,
      queryParameters: {'subject': subject},
    );
    try {
      if (await canLaunchUrl(uri)) {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
      } else {
        _showCopyEmailDialog();
      }
    } catch (_) {
      _showCopyEmailDialog();
    }
  }

  Future<void> _launchUrlString(String urlStr) async {
    final uri = Uri.tryParse(urlStr);
    if (uri != null && await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  void _showCopyEmailDialog() {
    if (!mounted) return;
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: context.colors.surfaceCard,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16.0)),
        title: Text(
          'Official Support Contact',
          style: TextStyle(fontWeight: FontWeight.bold, color: context.colors.textPrimary),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Please direct all privacy, licensing, and support inquiries to:',
              style: TextStyle(color: context.colors.textSecondary),
            ),
            SizedBox(height: 12.0),
            SelectableText(
              LegalContent.officialEmail,
              style: TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 16.0,
                color: context.colors.accentTint,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text('Close', style: TextStyle(color: context.colors.accentTint)),
          ),
        ],
      ),
    );
  }

  void _navigateBack(BuildContext context) {
    final router = GoRouter.maybeOf(context);
    if (router != null) {
      if (router.canPop()) {
        router.pop();
      } else {
        router.go('/settings');
      }
    } else if (Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        _navigateBack(context);
      },
      child: Scaffold(
        backgroundColor: context.colors.backgroundPrimary,
        appBar: AppBar(
          backgroundColor: context.colors.backgroundPrimary,
          elevation: 0,
          scrolledUnderElevation: 0,
          centerTitle: false,
          leading: IconButton(
            icon: Icon(Icons.arrow_back_rounded, color: context.colors.textPrimary),
            tooltip: 'Back',
            onPressed: () => _navigateBack(context),
          ),
        title: Text(
          'Legal & Release Info',
          style: TextStyle(
            fontSize: 20.0,
            fontWeight: FontWeight.w700,
            color: context.colors.textPrimary,
            letterSpacing: 0.1,
          ),
        ),
        actions: [
          IconButton(
            icon: Icon(Icons.mail_outline_rounded, color: context.colors.textPrimary),
            tooltip: 'Contact Support',
            onPressed: () => _launchEmail(),
          ),
          const SizedBox(width: 8.0),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(48.0),
          child: Container(
            height: 48.0,
            padding: EdgeInsets.symmetric(horizontal: 16.0),
            child: TabBar(
              controller: _tabController,
              isScrollable: true,
              tabAlignment: TabAlignment.start,
              indicatorColor: context.colors.accentTint,
              indicatorWeight: 3.0,
              labelColor: context.colors.textPrimary,
              unselectedLabelColor: context.colors.textSecondary,
              labelStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
              unselectedLabelStyle: const TextStyle(fontWeight: FontWeight.w500, fontSize: 13.5),
              tabs: const [
                Tab(text: 'Privacy Policy'),
                Tab(text: 'Terms of Service'),
                Tab(text: 'Open Source Licenses'),
                Tab(text: 'About v2.0.0'),
              ],
            ),
          ),
        ),
      ),
      body: TabBarView(
        controller: _tabController,
        children: [
          _buildDocumentView(
            title: 'Privacy Policy',
            subtitle: 'Version ${LegalContent.currentVersion} • Updated ${LegalContent.releaseDate}',
            badge: 'Local-First Data Protection',
            sections: LegalContent.privacyPolicy,
            emailSubject: 'Miee Privacy Request (v2.0.0)',
          ),
          _buildDocumentView(
            title: 'Terms of Service',
            subtitle: 'Version ${LegalContent.currentVersion} • Updated ${LegalContent.releaseDate}',
            badge: 'User Agreement & Disclaimers',
            sections: LegalContent.termsOfService,
            emailSubject: 'Miee Terms Inquiry (v2.0.0)',
          ),
          _buildLicensesView(),
          _buildAboutView(),
        ],
      ),
    ),
  );
}

  // ── 1 & 2. DOCUMENT SECTION VIEW ──────────────────────────────────────────

  Widget _buildDocumentView({
    required String title,
    required String subtitle,
    required String badge,
    required List<LegalSection> sections,
    required String emailSubject,
  }) {
    return ListView(
      padding: EdgeInsets.fromLTRB(16.0, 16.0, 16.0, 36.0),
      children: [
        // Header Card
        Container(
          padding: EdgeInsets.all(20.0),
          decoration: BoxDecoration(
            color: context.colors.surfaceCard,
            borderRadius: BorderRadius.circular(16.0),
            border: Border.all(color: context.colors.borderSubtle.withOpacity(0.8)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: EdgeInsets.symmetric(horizontal: 10.0, vertical: 4.0),
                decoration: BoxDecoration(
                  color: context.colors.accentTint.withOpacity(0.12),
                  borderRadius: BorderRadius.circular(8.0),
                ),
                child: Text(
                  badge,
                  style: TextStyle(
                    fontSize: 12.0,
                    fontWeight: FontWeight.w700,
                    color: context.colors.accentTint,
                  ),
                ),
              ),
              SizedBox(height: 12.0),
              Text(
                title,
                style: TextStyle(
                  fontSize: 22.0,
                  fontWeight: FontWeight.bold,
                  color: context.colors.textPrimary,
                ),
              ),
              SizedBox(height: 4.0),
              Text(
                subtitle,
                style: TextStyle(
                  fontSize: 13.0,
                  color: context.colors.textSecondary,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16.0),

        // Section Cards
        ...sections.map((section) {
          return Container(
            margin: EdgeInsets.only(bottom: 14.0),
            padding: EdgeInsets.all(18.0),
            decoration: BoxDecoration(
              color: context.colors.surfaceCard,
              borderRadius: BorderRadius.circular(16.0),
              border: Border.all(color: context.colors.borderSubtle.withOpacity(0.6)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  section.title,
                  style: TextStyle(
                    fontSize: 16.0,
                    fontWeight: FontWeight.bold,
                    color: context.colors.textPrimary,
                  ),
                ),
                if (section.summary != null) ...[
                  SizedBox(height: 6.0),
                  Text(
                    section.summary!,
                    style: TextStyle(
                      fontSize: 13.0,
                      fontWeight: FontWeight.w600,
                      color: context.colors.accentTint,
                    ),
                  ),
                ],
                const SizedBox(height: 10.0),
                ...section.paragraphs.map(
                  (p) => Padding(
                    padding: EdgeInsets.only(bottom: 8.0),
                    child: Text(
                      p,
                      style: TextStyle(
                        fontSize: 14.0,
                        height: 1.55,
                        color: context.colors.textSecondary,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
        }),

        // Support Contact Card
        Container(
          padding: EdgeInsets.all(20.0),
          decoration: BoxDecoration(
            color: context.colors.surfaceCard,
            borderRadius: BorderRadius.circular(16.0),
            border: Border.all(color: context.colors.accentTint.withOpacity(0.3)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Questions or Requests?',
                style: TextStyle(
                  fontSize: 16.0,
                  fontWeight: FontWeight.bold,
                  color: context.colors.textPrimary,
                ),
              ),
              SizedBox(height: 6.0),
              Text(
                'For data privacy requests, account deletion, or legal questions, reach out to our official email address:',
                style: TextStyle(fontSize: 13.5, color: context.colors.textSecondary),
              ),
              SizedBox(height: 12.0),
              OutlinedButton.icon(
                icon: Icon(Icons.send_rounded, size: 16.0, color: context.colors.accentTint),
                label: Text(
                  LegalContent.officialEmail,
                  style: TextStyle(fontWeight: FontWeight.bold, color: context.colors.textPrimary),
                ),
                style: OutlinedButton.styleFrom(
                  side: BorderSide(color: context.colors.accentTint),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10.0)),
                  padding: const EdgeInsets.symmetric(horizontal: 14.0, vertical: 10.0),
                ),
                onPressed: () => _launchEmail(subject: emailSubject),
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ── 3. OPEN SOURCE LICENSES VIEW ──────────────────────────────────────────

  Widget _buildLicensesView() {
    final filtered = LegalContent.dependencies.where((dep) {
      if (_filterOnlyDirect && !dep.isDirect) return false;
      if (_licenseQuery.isEmpty) return true;
      final q = _licenseQuery.toLowerCase();
      return dep.name.toLowerCase().contains(q) ||
          dep.license.toLowerCase().contains(q) ||
          dep.author.toLowerCase().contains(q) ||
          dep.purpose.toLowerCase().contains(q);
    }).toList();

    return Column(
      children: [
        // Search & Filter Header
        Container(
          color: context.colors.backgroundPrimary,
          padding: const EdgeInsets.fromLTRB(16.0, 12.0, 16.0, 8.0),
          child: Column(
            children: [
              TextField(
                controller: _licenseSearchController,
                onChanged: (val) => setState(() => _licenseQuery = val.trim()),
                decoration: InputDecoration(
                  hintText: 'Search 167 dependencies or licenses...',
                  hintStyle: TextStyle(fontSize: 13.5, color: context.colors.textSecondary),
                  prefixIcon: Icon(Icons.search_rounded, color: context.colors.textSecondary),
                  suffixIcon: _licenseQuery.isNotEmpty
                      ? IconButton(
                          icon: Icon(Icons.clear, size: 18, color: context.colors.textSecondary),
                          onPressed: () {
                            _licenseSearchController.clear();
                            setState(() => _licenseQuery = '');
                          },
                        )
                      : null,
                  filled: true,
                  fillColor: context.colors.surfaceCard,
                  contentPadding: EdgeInsets.symmetric(horizontal: 16.0, vertical: 10.0),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12.0),
                    borderSide: BorderSide(color: context.colors.borderSubtle.withOpacity(0.8)),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12.0),
                    borderSide: BorderSide(color: context.colors.borderSubtle.withOpacity(0.8)),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12.0),
                    borderSide: BorderSide(color: context.colors.accentTint, width: 1.5),
                  ),
                ),
              ),
              const SizedBox(height: 8.0),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      FilterChip(
                        selected: _filterOnlyDirect,
                        label: Text('Direct (19)', style: TextStyle(fontSize: 12.0)),
                        selectedColor: context.colors.accentTint.withOpacity(0.2),
                        backgroundColor: context.colors.surfaceCard,
                        checkmarkColor: context.colors.accentTint,
                        onSelected: (val) => setState(() => _filterOnlyDirect = val),
                      ),
                      SizedBox(width: 8.0),
                      Text(
                        '${filtered.length} packages shown',
                        style: TextStyle(fontSize: 12.0, color: context.colors.textSecondary),
                      ),
                    ],
                  ),
                  TextButton.icon(
                    icon: Icon(Icons.open_in_new_rounded, size: 14.0, color: context.colors.accentTint),
                    label: Text('Flutter License Page', style: TextStyle(fontSize: 12.0, color: context.colors.accentTint, fontWeight: FontWeight.bold)),
                    onPressed: () {
                      showLicensePage(
                        context: context,
                        applicationName: 'Miee',
                        applicationVersion: '2.0.0 (Build 2)',
                        applicationIcon: Padding(
                          padding: EdgeInsets.symmetric(vertical: 8.0),
                          child: Image.asset(
                            'assets/logo/miee_launcher_512.png',
                            width: 64,
                            height: 64,
                            errorBuilder: (_, __, ___) => Icon(Icons.music_note, size: 48, color: context.colors.accentTint),
                          ),
                        ),
                        applicationLegalese: 'Copyright © 2024–2026 Miee Maintainers.\nThird-party open-source notices documented in docs/OPEN_SOURCE_NOTICES.md.\nOfficial contact: imposterz.rev02@gmail.com',
                      );
                    },
                  ),
                ],
              ),
            ],
          ),
        ),

        // List of Dependencies
        Expanded(
          child: ListView.builder(
            padding: EdgeInsets.fromLTRB(16.0, 4.0, 16.0, 36.0),
            itemCount: filtered.length,
            itemBuilder: (context, index) {
              final dep = filtered[index];
              return Container(
                margin: EdgeInsets.only(bottom: 8.0),
                decoration: BoxDecoration(
                  color: context.colors.surfaceCard,
                  borderRadius: BorderRadius.circular(12.0),
                  border: Border.all(color: context.colors.borderSubtle.withOpacity(0.6)),
                ),
                child: ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 4.0),
                  title: Row(
                    children: [
                      Flexible(
                        child: Text(
                          dep.name,
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 14.5,
                            color: context.colors.textPrimary,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      SizedBox(width: 8.0),
                      Container(
                        padding: EdgeInsets.symmetric(horizontal: 6.0, vertical: 2.0),
                        decoration: BoxDecoration(
                          color: context.colors.borderSubtle.withOpacity(0.5),
                          borderRadius: BorderRadius.circular(4.0),
                        ),
                        child: Text(
                          'v${dep.version}',
                          style: TextStyle(fontSize: 11.0, color: context.colors.textPrimary, fontWeight: FontWeight.w600),
                        ),
                      ),
                      if (dep.isDirect) ...[
                        SizedBox(width: 6.0),
                        Container(
                          padding: EdgeInsets.symmetric(horizontal: 6.0, vertical: 2.0),
                          decoration: BoxDecoration(
                            color: context.colors.accentTint.withOpacity(0.12),
                            borderRadius: BorderRadius.circular(4.0),
                          ),
                          child: Text(
                            'Direct',
                            style: TextStyle(fontSize: 10.0, color: context.colors.accentTint, fontWeight: FontWeight.bold),
                          ),
                        ),
                      ],
                    ],
                  ),
                  subtitle: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(height: 4.0),
                      Text(
                        dep.purpose.isNotEmpty
                            ? dep.purpose
                            : (dep.author.isNotEmpty ? 'By ${dep.author}' : 'Transitive Flutter dependency'),
                        style: TextStyle(fontSize: 12.5, color: context.colors.textSecondary),
                      ),
                      const SizedBox(height: 6.0),
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6.0, vertical: 2.0),
                            decoration: BoxDecoration(
                              color: dep.license == 'MIT'
                                  ? Colors.green.withOpacity(0.12)
                                  : dep.license.contains('BSD')
                                      ? Colors.blue.withOpacity(0.12)
                                      : dep.license.contains('Apache')
                                          ? Colors.orange.withOpacity(0.12)
                                          : Colors.purple.withOpacity(0.12),
                              borderRadius: BorderRadius.circular(4.0),
                            ),
                            child: Text(
                              dep.license,
                              style: TextStyle(
                                fontSize: 11.0,
                                fontWeight: FontWeight.w600,
                                color: dep.license == 'MIT'
                                    ? Colors.green[800]
                                    : dep.license.contains('BSD')
                                        ? Colors.blue[800]
                                        : dep.license.contains('Apache')
                                            ? Colors.orange[900]
                                            : Colors.purple[800],
                              ),
                            ),
                          ),
                          const Spacer(),
                          InkWell(
                            onTap: () => _launchUrlString(dep.url),
                            child: Padding(
                              padding: EdgeInsets.symmetric(vertical: 2.0, horizontal: 4.0),
                              child: Row(
                                children: [
                                  Text(
                                    'Upstream',
                                    style: TextStyle(fontSize: 11.5, color: context.colors.accentTint, fontWeight: FontWeight.w600),
                                  ),
                                  SizedBox(width: 2.0),
                                  Icon(Icons.arrow_outward, size: 12.0, color: context.colors.accentTint),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  // ── 4. ABOUT & RELEASE INFORMATION VIEW ───────────────────────────────────

  Widget _buildAboutView() {
    return ListView(
      padding: EdgeInsets.fromLTRB(16.0, 16.0, 16.0, 36.0),
      children: [
        // App Hero Header
        Container(
          padding: EdgeInsets.all(24.0),
          decoration: BoxDecoration(
            color: context.colors.surfaceCard,
            borderRadius: BorderRadius.circular(16.0),
            border: Border.all(color: context.colors.borderSubtle.withOpacity(0.8)),
          ),
          child: Column(
            children: [
              Image.asset(
                'assets/logo/miee_launcher_512.png',
                width: 72,
                height: 72,
                errorBuilder: (_, __, ___) => Icon(Icons.music_note, size: 60, color: context.colors.accentTint),
              ),
              SizedBox(height: 12.0),
              Text(
                'Miee',
                style: TextStyle(
                  fontSize: 26.0,
                  fontWeight: FontWeight.bold,
                  color: context.colors.textPrimary,
                  fontFamily: 'Playfair Display',
                ),
              ),
              SizedBox(height: 4.0),
              Container(
                padding: EdgeInsets.symmetric(horizontal: 10.0, vertical: 4.0),
                decoration: BoxDecoration(
                  color: context.colors.accentTint.withOpacity(0.12),
                  borderRadius: BorderRadius.circular(12.0),
                ),
                child: Text(
                  'Version 2.0.0 (Build 2) • Production Release',
                  style: TextStyle(
                    fontSize: 12.0,
                    fontWeight: FontWeight.w700,
                    color: context.colors.accentTint,
                  ),
                ),
              ),
              SizedBox(height: 10.0),
              Text(
                'A minimalist, local-first music player application crafted with Flutter & Material 3.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13.5, color: context.colors.textSecondary),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16.0),

        // Release Sections
        ...LegalContent.releaseNotes.map((section) {
          return Container(
            margin: EdgeInsets.only(bottom: 14.0),
            padding: EdgeInsets.all(18.0),
            decoration: BoxDecoration(
              color: context.colors.surfaceCard,
              borderRadius: BorderRadius.circular(16.0),
              border: Border.all(color: context.colors.borderSubtle.withOpacity(0.6)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  section.title,
                  style: TextStyle(
                    fontSize: 16.0,
                    fontWeight: FontWeight.bold,
                    color: context.colors.textPrimary,
                  ),
                ),
                if (section.summary != null) ...[
                  SizedBox(height: 4.0),
                  Text(
                    section.summary!,
                    style: TextStyle(
                      fontSize: 13.0,
                      fontWeight: FontWeight.w600,
                      color: context.colors.accentTint,
                    ),
                  ),
                ],
                const SizedBox(height: 10.0),
                ...section.paragraphs.map(
                  (p) => Padding(
                    padding: EdgeInsets.only(bottom: 8.0),
                    child: Text(
                      p,
                      style: TextStyle(
                        fontSize: 14.0,
                        height: 1.55,
                        color: context.colors.textSecondary,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
        }),

        // Maintainer Contact Card
        Container(
          padding: EdgeInsets.all(20.0),
          decoration: BoxDecoration(
            color: context.colors.surfaceCard,
            borderRadius: BorderRadius.circular(16.0),
            border: Border.all(color: context.colors.borderSubtle.withOpacity(0.8)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Designated Support Contact',
                style: TextStyle(
                  fontSize: 16.0,
                  fontWeight: FontWeight.bold,
                  color: context.colors.textPrimary,
                ),
              ),
              SizedBox(height: 6.0),
              Text(
                'For bugs, general support, copyright, and licensing inquiries:',
                style: TextStyle(fontSize: 13.5, color: context.colors.textSecondary),
              ),
              const SizedBox(height: 12.0),
              ElevatedButton.icon(
                icon: Icon(Icons.email_outlined, size: 16.0, color: Colors.white),
                label: Text(
                  LegalContent.officialEmail,
                  style: TextStyle(fontWeight: FontWeight.bold, color: Colors.white),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: context.colors.accentTint,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10.0)),
                  padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 12.0),
                ),
                onPressed: () => _launchEmail(subject: 'Miee v2.0.0 Support'),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

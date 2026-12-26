import 'dart:convert';

import 'package:fliq_mobile/core/auth/auth_repository.dart';
import 'package:fliq_mobile/core/auth/auth_state.dart';
import 'package:fliq_mobile/core/auth/fliq_user.dart';
import 'package:fliq_mobile/core/data/fliq_api.dart';
import 'package:fliq_mobile/core/links/deep_links.dart';
import 'package:fliq_mobile/core/models/inbox.dart';
import 'package:fliq_mobile/core/networking/api_client.dart';
import 'package:fliq_mobile/features/opportunity/applications_screen.dart';
import 'package:fliq_mobile/features/opportunity/contract_screen.dart';
import 'package:fliq_mobile/features/opportunity/deals_screen.dart';
import 'package:fliq_mobile/features/opportunity/listing_editor_screen.dart';
import 'package:fliq_mobile/features/opportunity/listing_screen.dart';
import 'package:fliq_mobile/features/opportunity/market_profile_screen.dart';
import 'package:fliq_mobile/features/opportunity/marketplace_screen.dart';
import 'package:fliq_mobile/features/opportunity/matches_screen.dart';
import 'package:fliq_mobile/core/models/opportunity.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';

import '../../helpers/fake_server.dart';
import '../../helpers/in_memory_token_storage.dart';

Future<void> _settle(WidgetTester tester, [int n = 10]) async {
  for (var i = 0; i < n; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// FLIQ OPPORTUNITY routes in front of the usual fake server. Everything
/// here is test data; the real marketplace starts empty.
class _OppServer {
  final base = FakeFliqServer();
  final requests = <http.Request>[];
  bool mine = false;
  String kind = 'brand';
  String? myApplication;
  String me = 'client';
  String contractStatus = 'active';
  String milestoneStatus = 'pending';
  List<String> actions = ['fund'];
  bool openToWork = false;
  final listingsList = <Map<String, dynamic>>[];
  final applications = <Map<String, dynamic>>[];
  final matches = <Map<String, dynamic>>[];
  final disputes = <Map<String, dynamic>>[];
  Map<String, dynamic> summary = {};
  final deals = <Map<String, dynamic>>[];

  http.Response _json(Object body, [int status = 200]) => http.Response.bytes(
    utf8.encode(jsonEncode(body)),
    status,
    headers: {'content-type': 'application/json; charset=utf-8'},
  );

  Map<String, dynamic> listing() => {
    'code': 'OPP12345',
    'kind': kind,
    'kindLabel': kind == 'service' ? 'Service' : 'Brand deal',
    'title': 'Promote our trail shoes',
    'description': 'Three short videos wearing our shoes on a hike.',
    'category': 'Sports & fitness',
    'skills': ['Video editing', 'Outdoors'],
    'budgetCoins': 3000,
    'remote': true,
    'status': 'open',
    'mine': mine,
    'link': 'https://fliqapp.app/o/OPP12345',
    'owner': userJson(id: 'id-bob', username: 'bob'),
    'applications': applications.length,
    'myApplication': myApplication == null
        ? null
        : {'id': 'a1', 'status': myApplication},
  };

  Map<String, dynamic> contract() => {
    'code': 'K1234567',
    'title': 'Trail shoes videos',
    'terms': 'Three 30 second videos, one round of changes.',
    'status': contractStatus,
    'commissionPct': 10,
    'totalCoins': 1000,
    'creatorGets': 900,
    'client': userJson(id: 'id-bob', username: 'bob'),
    'creator': userJson(id: 'u1', username: 'alice'),
    'me': me,
    'proposedBy': 'id-bob',
    'canAnswerOffer': contractStatus == 'offered' && me == 'creator',
    'conversationId': 'c-deal',
    'milestones': [
      {
        'id': 'm1',
        'title': 'First video',
        'coins': 1000,
        'creatorGets': 900,
        'status': milestoneStatus,
        'paidDiamonds': milestoneStatus == 'released' ? 900 : 0,
        'commissionCoins': milestoneStatus == 'released' ? 100 : 0,
        'refundedCoins': 0,
        'actions': actions,
      },
    ],
    'disputes': disputes,
    'history': [
      {
        'kind': 'contract_offered',
        'by': 'bob',
        'at': DateTime.now().toUtc().toIso8601String(),
      },
    ],
  };

  late final client = MockClient((r) async {
    final path = r.url.path.replaceFirst('/api', '');
    if (!path.startsWith('/opportunity')) {
      final copy = http.Request(r.method, r.url)
        ..headers.addAll(r.headers)
        ..bodyBytes = r.bodyBytes;
      return http.Response.fromStream(await base.client.send(copy));
    }
    requests.add(r);
    final body = r.body.isEmpty
        ? <String, dynamic>{}
        : (jsonDecode(r.body) as Map).cast<String, dynamic>();
    if (path == '/opportunity' && r.method == 'GET') {
      return _json({'listings': listingsList, 'personalised': openToWork});
    }
    if (path == '/opportunity' && r.method == 'POST') {
      mine = true;
      return _json({'listing': listing()}, 201);
    }
    if (path == '/opportunity/profile' && r.method == 'GET') {
      return _json({
        'profile': {'openToWork': openToWork, 'skills': <String>[]},
        'verifiedSkills': ['Video editing'],
        'commissionPct': 10,
      });
    }
    if (path == '/opportunity/profile' && r.method == 'PATCH') {
      openToWork = body['openToWork'] == true;
      return _json({
        'profile': {
          'openToWork': openToWork,
          'headline': body['headline'],
          'skills': body['skills'],
        },
        'verifiedSkills': ['Video editing'],
        'commissionPct': 10,
      });
    }
    if (path == '/opportunity/deals') {
      return _json({
        'contracts': deals,
        'summary': summary,
        'commissionPct': 10,
      });
    }
    if (path == '/opportunity/contracts' && r.method == 'POST') {
      contractStatus = 'offered';
      return _json({'contract': contract()}, 201);
    }
    if (path == '/opportunity/contracts/K1234567' && r.method == 'GET') {
      return _json({'contract': contract()});
    }
    final ms = RegExp(r'/contracts/K1234567/milestones/m1/(\w+)$')
        .firstMatch(path);
    if (ms != null) {
      switch (ms.group(1)) {
        case 'fund':
          milestoneStatus = 'funded';
          actions = ['approve', 'dispute'];
        case 'approve':
          milestoneStatus = 'released';
          actions = [];
          contractStatus = 'completed';
        case 'submit':
          milestoneStatus = 'submitted';
          actions = ['refund', 'dispute'];
        case 'dispute':
          milestoneStatus = 'disputed';
          contractStatus = 'disputed';
          actions = [];
          disputes.add({
            'id': 'd1',
            'milestoneId': 'm1',
            'openedBy': 'alice',
            'reason': body['reason'],
            'details': body['details'],
            'status': 'open',
          });
      }
      return _json({'contract': contract()});
    }
    final ca = RegExp(r'/contracts/K1234567/(accept|decline|cancel)$')
        .firstMatch(path);
    if (ca != null) {
      contractStatus = switch (ca.group(1)) {
        'accept' => 'active',
        'decline' => 'declined',
        _ => 'cancelled',
      };
      return _json({'contract': contract()});
    }
    if (path == '/opportunity/OPP12345' && r.method == 'GET') {
      return _json({'listing': listing(), 'commissionPct': 10});
    }
    if (path == '/opportunity/OPP12345/apply' && r.method == 'POST') {
      myApplication = 'pending';
      return _json({'ok': true}, 201);
    }
    if (path == '/opportunity/OPP12345/applications') {
      return _json({'applications': applications});
    }
    if (path == '/opportunity/OPP12345/matches') {
      return _json({'matches': matches});
    }
    if (path == '/opportunity/OPP12345/invite') return _json({'ok': true});
    return _json({'error': 'Not found'}, 404);
  });

  Iterable<http.Request> hits(String method, Pattern p) =>
      requests.where((r) => r.method == method && r.url.path.contains(p));
}

Widget _wrap(_OppServer server, Widget home) {
  final storage = InMemoryTokenStorage('tok-1');
  final client = ApiClient(
    baseUrl: 'http://test/api',
    tokenStorage: storage,
    client: server.client,
  );
  final auth = AuthState(
    repository: AuthRepository(apiClient: client, tokenStorage: storage),
  )..user = FliqUser(id: 'u1', username: 'alice', displayName: 'Alice');
  return MultiProvider(
    providers: [
      Provider<FliqApi>.value(value: FliqApi(client)),
      ChangeNotifierProvider<AuthState>.value(value: auth),
    ],
    child: MaterialApp(home: home),
  );
}

Listing _listing(_OppServer s) => Listing.fromJson(s.listing());

void main() {
  testWidgets('an empty marketplace says so and offers a work profile', (
    tester,
  ) async {
    final s = _OppServer();
    await tester.pumpWidget(_wrap(s, const MarketplaceScreen()));
    await _settle(tester);
    expect(find.byKey(const Key('opp_profile_hint')), findsOneWidget);
    expect(find.textContaining('Be the first'), findsOneWidget);
  });

  testWidgets('listings show in the marketplace', (tester) async {
    final s = _OppServer()..listingsList.add(_OppServer().listing());
    await tester.pumpWidget(_wrap(s, const MarketplaceScreen()));
    await _settle(tester);
    expect(find.byKey(const Key('listing_OPP12345')), findsOneWidget);
    expect(find.text('Promote our trail shoes'), findsOneWidget);
  });

  testWidgets('apply with a message and a price', (tester) async {
    final s = _OppServer();
    await tester.pumpWidget(_wrap(s, const ListingScreen(code: 'OPP12345')));
    await _settle(tester);
    await tester.scrollUntilVisible(
      find.byKey(const Key('opp_apply')),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byKey(const Key('opp_apply')));
    await _settle(tester);
    await tester.enterText(
      find.byKey(const Key('opp_apply_message')),
      'I hike every weekend and edit my own videos.',
    );
    await tester.pump();
    await tester.enterText(find.byKey(const Key('opp_apply_coins')), '2500');
    await tester.tap(find.byKey(const Key('opp_apply_send')));
    await _settle(tester);
    final sent = s.hits('POST', '/OPP12345/apply').single;
    final b = jsonDecode(sent.body) as Map;
    expect(b['proposedCoins'], 2500);
    expect(b['message'], contains('hike'));
    await tester.scrollUntilVisible(
      find.byKey(const Key('opp_my_application')),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Application sent'), findsOneWidget);
  });

  testWidgets('posting needs a title and description', (tester) async {
    final s = _OppServer();
    await tester.pumpWidget(_wrap(s, const ListingEditorScreen()));
    await _settle(tester);
    await tester.scrollUntilVisible(
      find.byKey(const Key('opp_save')),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byKey(const Key('opp_save')));
    await _settle(tester);
    expect(find.textContaining('at least 4 letters'), findsOneWidget);
    expect(s.hits('POST', '/opportunity'), isEmpty);
  });

  testWidgets('owner sees an application with a scam warning and sends a '
      'contract', (tester) async {
    final s = _OppServer()
      ..mine = true
      ..applications.add({
        'id': 'a1',
        'status': 'pending',
        'message': 'Pay me on whatsapp first',
        'proposedCoins': 1000,
        'warning': 'This mentions paying outside FLIQ.',
        'applicant': userJson(id: 'u2', username: 'carol'),
        'verifiedSkills': ['Video editing'],
      });
    await tester.pumpWidget(_wrap(s, ApplicationsScreen(listing: _listing(s))));
    await _settle(tester);
    expect(find.byKey(const Key('opp_app_warning_a1')), findsOneWidget);
    await tester.tap(find.byKey(const Key('opp_app_offer_a1')));
    await _settle(tester);
    await tester.enterText(
      find.byKey(const Key('contract_terms')),
      'Three videos, one round of changes.',
    );
    await tester.pump();
    expect(find.byKey(const Key('contract_total')), findsOneWidget);
    expect(find.text('Total: 1,000 coins'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.byKey(const Key('contract_send')),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byKey(const Key('contract_send')));
    await _settle(tester, 15);
    final b = jsonDecode(s.hits('POST', '/contracts').single.body) as Map;
    expect(b['applicationId'], 'a1');
    expect((b['milestones'] as List).single['coins'], 1000);
    // Opens the new contract.
    expect(find.text('Offer sent'), findsOneWidget);
  });

  testWidgets('the creator accepts an offered contract', (tester) async {
    final s = _OppServer()
      ..me = 'creator'
      ..contractStatus = 'offered'
      ..actions = [];
    await tester.pumpWidget(_wrap(s, const ContractScreen(code: 'K1234567')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('contract_accept')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('opp_confirm_yes')));
    await _settle(tester);
    expect(s.hits('POST', '/K1234567/accept'), hasLength(1));
    expect(find.text('In progress'), findsOneWidget);
  });

  testWidgets('the client funds then approves a milestone', (tester) async {
    final s = _OppServer();
    await tester.pumpWidget(_wrap(s, const ContractScreen(code: 'K1234567')));
    await _settle(tester);
    expect(find.text('900 diamonds'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.byKey(const Key('milestone_fund_m1')),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byKey(const Key('milestone_fund_m1')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('opp_confirm_yes')));
    await _settle(tester);
    expect(s.hits('POST', '/milestones/m1/fund'), hasLength(1));
    await tester.scrollUntilVisible(
      find.byKey(const Key('milestone_approve_m1')),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byKey(const Key('milestone_approve_m1')));
    await _settle(tester);
    expect(find.textContaining('10% FLIQ commission'), findsOneWidget);
    await tester.tap(find.byKey(const Key('opp_confirm_yes')));
    await _settle(tester);
    expect(s.hits('POST', '/milestones/m1/approve'), hasLength(1));
    expect(find.text('Completed'), findsOneWidget);
  });

  testWidgets('the creator delivers with a note and a link', (tester) async {
    final s = _OppServer()
      ..me = 'creator'
      ..milestoneStatus = 'funded'
      ..actions = ['submit', 'refund', 'dispute'];
    await tester.pumpWidget(_wrap(s, const ContractScreen(code: 'K1234567')));
    await _settle(tester);
    await tester.scrollUntilVisible(
      find.byKey(const Key('milestone_submit_m1')),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byKey(const Key('milestone_submit_m1')));
    await _settle(tester);
    await tester.enterText(
      find.byKey(const Key('opp_dialog_text')),
      'First video is up',
    );
    await tester.enterText(
      find.byKey(const Key('opp_dialog_link')),
      'https://fliqapp.app/video/v1',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('opp_dialog_ok')));
    await _settle(tester);
    final b =
        jsonDecode(s.hits('POST', '/milestones/m1/submit').single.body) as Map;
    expect(b['note'], 'First video is up');
    expect(b['link'], 'https://fliqapp.app/video/v1');
  });

  testWidgets('opening a dispute keeps the coins held', (tester) async {
    final s = _OppServer()
      ..me = 'creator'
      ..milestoneStatus = 'submitted'
      ..actions = ['refund', 'dispute'];
    await tester.pumpWidget(_wrap(s, const ContractScreen(code: 'K1234567')));
    await _settle(tester);
    await tester.scrollUntilVisible(
      find.byKey(const Key('milestone_dispute_m1')),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byKey(const Key('milestone_dispute_m1')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('dispute_reason_unresponsive')));
    await _settle(tester);
    await tester.enterText(
      find.byKey(const Key('opp_dialog_text')),
      'They stopped replying after I delivered.',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('opp_dialog_ok')));
    await _settle(tester);
    final b =
        jsonDecode(s.hits('POST', '/milestones/m1/dispute').single.body) as Map;
    expect(b['reason'], 'unresponsive');
    expect(find.text('In dispute', skipOffstage: false), findsOneWidget);
    await tester.scrollUntilVisible(
      find.byKey(const Key('contract_dispute_d1')),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.textContaining('Waiting for the FLIQ team'), findsOneWidget);
  });

  testWidgets('my deals shows only real numbers', (tester) async {
    final s = _OppServer()
      ..summary = {'earnedDiamonds': 900, 'commissionPaid': 100}
      ..deals.add({
        'code': 'K1234567',
        'title': 'Trail shoes videos',
        'status': 'completed',
        'me': 'creator',
        'other': userJson(id: 'id-bob', username: 'bob'),
        'totalCoins': 1000,
        'milestones': 1,
        'done': 1,
      });
    await tester.pumpWidget(_wrap(s, const DealsScreen()));
    await _settle(tester);
    expect(find.text('900 diamonds'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.byKey(const Key('deal_K1234567')),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.byKey(const Key('deal_K1234567')), findsOneWidget);
  });

  testWidgets('turning on open to work saves the profile', (tester) async {
    final s = _OppServer();
    await tester.pumpWidget(_wrap(s, const MarketProfileScreen()));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('opp_open_to_work')));
    await tester.pump();
    await tester.enterText(
      find.byKey(const Key('opp_profile_skills')),
      'Editing, Drone',
    );
    await tester.scrollUntilVisible(
      find.byKey(const Key('opp_profile_save')),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byKey(const Key('opp_profile_save')));
    await _settle(tester);
    final b = jsonDecode(s.hits('PATCH', '/profile').single.body) as Map;
    expect(b['openToWork'], true);
    expect(b['skills'], ['Editing', 'Drone']);
  });

  testWidgets('matches explain why and can be invited', (tester) async {
    final s = _OppServer()
      ..mine = true
      ..matches.add({
        'user': userJson(id: 'u3', username: 'dan'),
        'headline': 'Outdoor videos',
        'why': ['Verified skill: Video editing'],
        'skills': ['Outdoors'],
        'verifiedSkills': ['Video editing'],
        'applied': false,
      });
    await tester.pumpWidget(_wrap(s, MatchesScreen(listing: _listing(s))));
    await _settle(tester);
    expect(find.text('Verified skill: Video editing'), findsOneWidget);
    await tester.tap(find.byKey(const Key('opp_invite_dan')));
    await _settle(tester);
    expect(s.hits('POST', '/OPP12345/invite'), hasLength(1));
    expect(find.text('Invited'), findsOneWidget);
  });

  test('notifications and links open listings and contracts', () {
    final n = FliqNotification.fromJson({
      'id': 'n1',
      'type': 'opportunity',
      'commentText': 'sent you a contract. [k:K1234567]',
      'actor': userJson(id: 'id-bob', username: 'bob'),
      'isRead': false,
      'createdAt': DateTime.now().toUtc().toIso8601String(),
    });
    expect(n.opportunityLink, (path: 'k', code: 'K1234567'));
    expect(n.sentence, isNot(contains('[k:')));
    final link = parseFliqLink(Uri.parse('https://fliqapp.app/o/opp12345'));
    expect(link, isA<OpportunityLink>());
    expect((link! as OpportunityLink).code, 'OPP12345');
  });
}

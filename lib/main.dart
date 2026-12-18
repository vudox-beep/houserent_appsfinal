import 'package:flutter/material.dart';
import 'dart:async';
import 'package:go_router/go_router.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'screens/home_screen.dart';
import 'screens/login_screen.dart';
import 'screens/register_screen.dart';
import 'screens/tenant/tenant_dashboard.dart';
import 'screens/tenant/tenant_hunt_chat_screen.dart';
import 'screens/tenant/rent_savings_screen.dart';
import 'screens/tenant/tenant_rent_support_screen.dart';
import 'screens/dealer/dealer_dashboard.dart';
import 'screens/dealer/agent_request_chat_screen.dart';
import 'screens/dealer/dealer_maintenance_screen.dart';
import 'screens/dealer/company_details_screen.dart';
import 'screens/rental_leases_screen.dart';
import 'screens/driver/driver_dashboard.dart';
import 'screens/driver/driver_identity_verification_screen.dart';
import 'screens/moving/tenant_moving_screen.dart';
import 'screens/moving/tenant_my_shifts_screen.dart';
import 'screens/advanced_search_screen.dart';
import 'screens/search_results_screen.dart';
import 'screens/property_details.dart';
import 'screens/dealer/dealer_identity_verification_screen.dart';
import 'screens/forgot_password_screen.dart';
import 'screens/splash_screen.dart';
import 'screens/notifications_screen.dart';
import 'screens/public_notifications_screen.dart';
import 'screens/video_walkthroughs_screen.dart';
import 'screens/tenant_requests_screen.dart';
import 'screens/zed_bine_screen.dart';
import 'screens/welcome_screen.dart';
import 'screens/near_me_map_screen.dart';
import 'screens/legal_document_screen.dart';
import 'services/notification_service.dart';
import 'services/firebase_messaging_service.dart';
import 'services/activity_log_service.dart';
import 'services/session_guard.dart';

final ValueNotifier<ThemeMode> appThemeNotifier = ValueNotifier(
  ThemeMode.system,
);

final GlobalKey<ScaffoldMessengerState> rootScaffoldMessengerKey =
    GlobalKey<ScaffoldMessengerState>();

void setAppThemeMode(ThemeMode mode) {
  if (appThemeNotifier.value == mode) return;
  WidgetsBinding.instance.addPostFrameCallback((_) {
    if (appThemeNotifier.value != mode) {
      appThemeNotifier.value = mode;
    }
  });
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  FlutterError.onError = (details) {
    FlutterError.presentError(details);
    debugPrint('Flutter error: ${details.exceptionAsString()}');
  };

  runApp(const HouseRentApp());
}

Future<void> _bootstrapServices() async {
  try {
    await Firebase.initializeApp();
    FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);
  } catch (error) {
    debugPrint('Firebase is waiting for its project configuration: $error');
  }

  try {
    await Supabase.initialize(
      url: 'https://zvrisevisfxtxiphzkuo.supabase.co',
      anonKey: 'sb_publishable_ccFKo_5mX3RBRKUm3gTmbg_VmU7I8Nl',
      debug: false,
    );
  } catch (error) {
    debugPrint('Supabase failed to start: $error');
  }

  try {
    await NotificationService.initialize();
  } catch (error) {
    debugPrint('Notification service failed to start: $error');
  }

  try {
    await NotificationService.startForegroundPolling(
      interval: const Duration(seconds: 20),
    );
  } catch (error) {
    debugPrint('Notification polling failed to start: $error');
  }

  try {
    if (Firebase.apps.isNotEmpty) {
      await FirebaseMessagingService.initialize();
    }
  } catch (error) {
    debugPrint('Firebase messaging failed to start: $error');
  }
}

void _attachAppActivityLogging(GoRouter router) {
  String? lastPath;
  router.routerDelegate.addListener(() {
    try {
      final path = router.routerDelegate.currentConfiguration.uri.path;
      if (path.isEmpty || path == lastPath) return;
      lastPath = path;
      unawaited(ActivityLogService.pageView(path));
    } catch (_) {}
  });
}

final GoRouter _router = GoRouter(
  initialLocation: '/',
  errorBuilder: (context, state) {
    // Helps when an old build is missing a new route (e.g. /driver-dashboard).
    return Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.link_off, size: 48, color: Colors.black45),
              const SizedBox(height: 12),
              Text(
                'Page not found\n${state.uri}',
                textAlign: TextAlign.center,
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 16),
              ElevatedButton(
                onPressed: () => context.go('/home'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFFFFC107),
                  foregroundColor: Colors.black87,
                ),
                child: const Text('Go home'),
              ),
              TextButton(
                onPressed: () => context.go('/login'),
                child: const Text('Back to login'),
              ),
            ],
          ),
        ),
      ),
    );
  },
  routes: [
    GoRoute(path: '/', builder: (context, state) => const SplashScreen()),
    GoRoute(
      path: '/welcome',
      builder: (context, state) => const WelcomeScreen(),
    ),
    GoRoute(
      path: '/near-me',
      builder: (context, state) => const NearMeMapScreen(),
    ),
    GoRoute(path: '/home', builder: (context, state) => const HomeScreen()),
    GoRoute(
      path: '/notifications',
      builder: (context, state) => const NotificationsScreen(),
    ),
    GoRoute(
      path: '/public-notifications',
      builder: (context, state) => const PublicNotificationsScreen(),
    ),
    GoRoute(
      path: '/video-walkthroughs',
      builder: (context, state) => const VideoWalkthroughsScreen(),
    ),
    GoRoute(
      path: '/tenant-requests',
      builder: (context, state) => const TenantRequestsScreen(),
    ),
    GoRoute(
      path: '/property/:id',
      builder: (context, state) => PropertyDetailsScreen(
        propertyId: int.parse(state.pathParameters['id']!),
      ),
    ),
    GoRoute(path: '/login', builder: (context, state) => const LoginScreen()),
    GoRoute(
      path: '/register',
      builder: (context, state) => const RegisterScreen(),
    ),
    GoRoute(
      path: '/privacy',
      builder: (context, state) => const LegalDocumentScreen(
        type: LegalDocumentType.privacy,
      ),
    ),
    GoRoute(
      path: '/terms',
      builder: (context, state) => const LegalDocumentScreen(
        type: LegalDocumentType.terms,
      ),
    ),
    GoRoute(
      path: '/forgot-password',
      builder: (context, state) => const ForgotPasswordScreen(),
    ),
    GoRoute(
      path: '/tenant-dashboard',
      builder: (context, state) {
        // If we pass an extra map like extra: {'tab': 4}, use it to open that tab
        final extra = state.extra as Map<String, dynamic>?;
        final tabIndex = extra?['tab'] as int? ?? 0;
        return TenantDashboard(initialTabIndex: tabIndex);
      },
    ),
    GoRoute(
      path: '/tenant-hunt-chat',
      builder: (context, state) => const TenantHuntChatScreen(),
    ),
    GoRoute(
      path: '/dealer-hunt-chat',
      builder: (context, state) => Scaffold(
        appBar: AppBar(
          title: const Text(
            'Messages',
            style: TextStyle(fontWeight: FontWeight.w800),
          ),
          backgroundColor: const Color(0xFF5A3D31),
          foregroundColor: Colors.white,
          elevation: 0,
        ),
        body: const AgentRequestChatListScreen(seekerMode: false),
      ),
    ),
    GoRoute(
      path: '/rent-savings',
      builder: (context, state) => const RentSavingsScreen(),
    ),
    GoRoute(
      path: '/tenant-rent-support',
      builder: (context, state) => const TenantRentSupportScreen(),
    ),
    GoRoute(
      path: '/tenant-rent-support/dispute/:id',
      builder: (context, state) => TenantDisputeChatScreen(
        caseId: int.parse(state.pathParameters['id']!),
      ),
    ),
    GoRoute(
      path: '/dealer-maintenance',
      builder: (context, state) => const Scaffold(
        body: SafeArea(child: DealerMaintenanceScreen()),
      ),
    ),
    GoRoute(
      path: '/rental-leases',
      builder: (context, state) {
        final isDealer = state.uri.queryParameters['dealer'] == '1';
        final rentalId = state.uri.queryParameters['rental_id'];
        return RentalLeasesScreen(
          isDealer: isDealer,
          preselectRentalId: rentalId,
        );
      },
    ),
    GoRoute(
      path: '/dealer-dashboard',
      builder: (context, state) => const DealerDashboard(),
    ),
    GoRoute(
      path: '/company-details',
      builder: (context, state) => const CompanyDetailsScreen(),
    ),
    GoRoute(
      path: '/driver-dashboard',
      builder: (context, state) => const DriverDashboard(),
    ),
    // Alias in case an older build navigates here
    GoRoute(
      path: '/driver',
      builder: (context, state) => const DriverDashboard(),
    ),
    GoRoute(
      path: '/moving',
      builder: (context, state) {
        final extra = state.extra;
        return TenantMovingScreen(
          resumeTrip: extra is Map<String, dynamic> ? extra : null,
        );
      },
    ),
    GoRoute(
      path: '/moving/my-shifts',
      builder: (context, state) => const TenantMyShiftsScreen(),
    ),
    GoRoute(
      path: '/dealer-identity-verification',
      builder: (context, state) {
        final userId = state.extra as String? ?? '';
        return DealerIdentityVerificationScreen(userId: userId);
      },
    ),
    GoRoute(
      path: '/driver-identity-verification',
      builder: (context, state) => const DriverIdentityVerificationScreen(),
    ),
    GoRoute(
      path: '/advanced-search',
      builder: (context, state) => const AdvancedSearchScreen(),
    ),
    GoRoute(
      path: '/search-results',
      builder: (context, state) {
        final extraParams = state.extra as Map<String, String>? ?? {};
        final queryParams = state.uri.queryParameters;
        final params = <String, String>{...queryParams, ...extraParams};
        return SearchResultsScreen(searchParams: params);
      },
    ),
    GoRoute(
      path: '/zed-bine',
      builder: (context, state) => const ZedBineScreen(),
    ),
  ],
);

class HouseRentApp extends StatefulWidget {
  const HouseRentApp({super.key});

  @override
  State<HouseRentApp> createState() => _HouseRentAppState();
}

class _HouseRentAppState extends State<HouseRentApp>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    SessionGuard.bind(router: _router, messengerKey: rootScaffoldMessengerKey);
    NotificationService.registerTapHandler(_handleNotificationTap);
    _attachAppActivityLogging(_router);
    // Ask for notification/background permission after the first screen is
    // visible. Requesting too early (no Activity) skips the Android 13+ dialog.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_bootstrapServices());
      unawaited(SessionGuard.checkStoredSession());
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _handleNotificationTap(Map<String, dynamic> data) async {
    try {
      final type = (data['type'] ?? '').toString().toLowerCase().trim();
      final event = (data['event'] ?? '').toString().toLowerCase().trim();
      final title = (data['title'] ?? '').toString().toLowerCase();
      final body = (data['body'] ?? data['message'] ?? '').toString().toLowerCase();
      final joined = '$type $event $title $body';
      final requestId = (data['request_id'] ?? '').toString().trim();
      final peerId = (data['peer_id'] ?? '').toString().trim();
      final propertyId = (data['property_id'] ?? '').toString().trim();
      final bookingId = (data['booking_id'] ?? '').toString().trim();

      final prefs = await SharedPreferences.getInstance();
      final role = (prefs.getString('role') ?? '').toLowerCase().trim();
      final isProvider =
          role == 'dealer' || role == 'agent' || role == 'company' || role == 'admin';

      // 1. Private Inbox / Chat messages -> jump straight to Inbox
      final isInboxChat =
          type.contains('chat') ||
          type.contains('inbox') ||
          type.contains('direct_message') ||
          type.contains('private_message') ||
          joined.contains('inbox') ||
          joined.contains('private message') ||
          joined.contains('sent you a message') ||
          joined.contains('new message from') ||
          (peerId.isNotEmpty && peerId != '0');
      if (isInboxChat) {
        _router.push(isProvider ? '/dealer-hunt-chat' : '/tenant-hunt-chat');
        return;
      }

      // 2. House Hunt Comments / Replies -> jump straight to House Hunt feed & comments
      final isHouseHuntComment =
          type.contains('house_hunt') ||
          type.contains('tenant_request') ||
          type.contains('comment') ||
          type.contains('reply') ||
          joined.contains('house hunt') ||
          joined.contains('house request') ||
          joined.contains('replied to your') ||
          joined.contains('commented on') ||
          (requestId.isNotEmpty && requestId != '0');
      if (isHouseHuntComment) {
        _router.push('/tenant-requests');
        return;
      }

      // 3. Property / New Listing -> jump straight to Property Details
      if (propertyId.isNotEmpty && propertyId != '0') {
        _router.push('/property/$propertyId');
        return;
      }

      // 4. Rent Savings -> jump straight to Rent Savings
      if (type.contains('savings') || joined.contains('rent savings')) {
        _router.push('/rent-savings');
        return;
      }

      // 5. Moving / Booking -> jump straight to Moving
      if (type.contains('moving') || (bookingId.isNotEmpty && bookingId != '0')) {
        _router.push('/moving');
        return;
      }

      // 6. Default -> Notifications screen
      _router.push('/notifications');
    } catch (_) {
      try {
        _router.push('/notifications');
      } catch (_) {}
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(SessionGuard.checkStoredSession());
    }
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: appThemeNotifier,
      builder: (context, currentMode, _) {
        return MaterialApp.router(
          title: 'HouseRent Africa',
          debugShowCheckedModeBanner: false,
          scaffoldMessengerKey: rootScaffoldMessengerKey,
          themeMode: currentMode,
          themeAnimationDuration: Duration.zero,
          theme: ThemeData(
            useMaterial3: true,
            brightness: Brightness.light,
            scaffoldBackgroundColor: Colors.white,
            primaryColor: const Color(0xFFFFC107),
            colorScheme: ColorScheme.fromSeed(
              seedColor: const Color(0xFF0F766E),
              primary: const Color(0xFF0F766E),
              secondary: const Color(0xFFFFC107),
              surface: Colors.white,
            ),
            appBarTheme: const AppBarTheme(
              backgroundColor: Colors.white,
              foregroundColor: Color(0xFF0F172A),
              elevation: 0,
              surfaceTintColor: Colors.transparent,
              shadowColor: Colors.transparent,
              scrolledUnderElevation: 0,
              titleTextStyle: TextStyle(
                color: Color(0xFF0F172A),
                fontSize: 18,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.2,
              ),
            ),
            bottomNavigationBarTheme: const BottomNavigationBarThemeData(
              backgroundColor: Colors.white,
              selectedItemColor: Color(0xFF0F766E),
              unselectedItemColor: Color(0xFF64748B),
              selectedLabelStyle: TextStyle(
                fontWeight: FontWeight.w700,
                fontSize: 11.5,
              ),
              unselectedLabelStyle: TextStyle(
                fontWeight: FontWeight.w500,
                fontSize: 11,
              ),
              elevation: 0,
              type: BottomNavigationBarType.fixed,
            ),
            cardTheme: CardThemeData(
              color: Colors.white,
              surfaceTintColor: Colors.transparent,
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: const BorderSide(color: Color(0xFFE8ECF2)),
              ),
            ),
            elevatedButtonTheme: ElevatedButtonThemeData(
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFFFFC107),
                foregroundColor: const Color(0xFF0F172A),
                elevation: 0,
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 12,
                ),
                textStyle: const TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 14,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
            inputDecorationTheme: InputDecorationTheme(
              filled: true,
              fillColor: Colors.white,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 14,
                vertical: 14,
              ),
              labelStyle: const TextStyle(color: Color(0xFF475569)),
              hintStyle: const TextStyle(color: Color(0xFF94A3B8)),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(
                  color: Color(0xFF0F766E),
                  width: 1.6,
                ),
              ),
            ),
            dividerTheme: const DividerThemeData(color: Color(0xFFE2E8F0)),
            dialogTheme: DialogThemeData(
              backgroundColor: Colors.white,
              surfaceTintColor: Colors.transparent,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(18),
              ),
              titleTextStyle: const TextStyle(
                color: Color(0xFF0F172A),
                fontSize: 19,
                fontWeight: FontWeight.w700,
              ),
              contentTextStyle: const TextStyle(
                color: Color(0xFF475569),
                fontSize: 15,
              ),
            ),
          ),
          darkTheme: ThemeData(
            useMaterial3: true,
            brightness: Brightness.dark,
            scaffoldBackgroundColor: const Color(0xFF0F1117),
            primaryColor: const Color(0xFFFFD54F),
            colorScheme: ColorScheme.fromSeed(
              brightness: Brightness.dark,
              seedColor: const Color(0xFFFFD54F),
              primary: const Color(0xFFFFD54F),
              secondary: Colors.white70,
              surface: const Color(0xFF181B22),
            ),
            appBarTheme: const AppBarTheme(
              backgroundColor: Color(0xFF181B22),
              foregroundColor: Colors.white,
              elevation: 0,
              surfaceTintColor: Colors.transparent,
              shadowColor: Colors.transparent,
              scrolledUnderElevation: 0,
              titleTextStyle: TextStyle(
                color: Colors.white,
                fontSize: 18,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.2,
              ),
            ),
            bottomNavigationBarTheme: const BottomNavigationBarThemeData(
              backgroundColor: Color(0xFF181B22),
              selectedItemColor: Color(0xFFFFD54F),
              unselectedItemColor: Colors.white54,
              selectedLabelStyle: TextStyle(
                fontWeight: FontWeight.w700,
                fontSize: 11.5,
              ),
              unselectedLabelStyle: TextStyle(
                fontWeight: FontWeight.w500,
                fontSize: 11,
              ),
              elevation: 0,
              type: BottomNavigationBarType.fixed,
            ),
            cardTheme: CardThemeData(
              color: const Color(0xFF181B22),
              surfaceTintColor: Colors.transparent,
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: BorderSide(color: Colors.white.withOpacity(0.08)),
              ),
            ),
            elevatedButtonTheme: ElevatedButtonThemeData(
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFFFFD54F),
                foregroundColor: const Color(0xFF0F172A),
                elevation: 0,
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 12,
                ),
                textStyle: const TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 14,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
            filledButtonTheme: FilledButtonThemeData(
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFFFFD54F),
                foregroundColor: const Color(0xFF0F172A),
                disabledBackgroundColor: Colors.white12,
                disabledForegroundColor: Colors.white38,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
            outlinedButtonTheme: OutlinedButtonThemeData(
              style: OutlinedButton.styleFrom(
                foregroundColor: const Color(0xFFFFD54F),
                side: const BorderSide(color: Color(0xFFFFD54F)),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
            textButtonTheme: TextButtonThemeData(
              style: TextButton.styleFrom(
                foregroundColor: const Color(0xFFFFD54F),
              ),
            ),
            inputDecorationTheme: InputDecorationTheme(
              filled: true,
              fillColor: const Color(0xFF222631),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 14,
                vertical: 14,
              ),
              labelStyle: const TextStyle(color: Colors.white70),
              hintStyle: const TextStyle(color: Colors.white38),
              prefixIconColor: Colors.white60,
              suffixIconColor: Colors.white60,
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(color: Colors.white.withOpacity(0.14)),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(
                  color: Color(0xFFFFD54F),
                  width: 1.6,
                ),
              ),
            ),
            dividerTheme: DividerThemeData(
              color: Colors.white.withOpacity(0.08),
            ),
            popupMenuTheme: PopupMenuThemeData(
              color: const Color(0xFF1F2430),
              surfaceTintColor: Colors.transparent,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
              textStyle: const TextStyle(color: Colors.white),
            ),
            dialogTheme: DialogThemeData(
              backgroundColor: const Color(0xFF1C2029),
              surfaceTintColor: Colors.transparent,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(18),
              ),
              titleTextStyle: const TextStyle(
                color: Colors.white,
                fontSize: 19,
                fontWeight: FontWeight.w700,
              ),
              contentTextStyle: const TextStyle(
                color: Colors.white70,
                fontSize: 15,
              ),
            ),
          ),
          routerConfig: _router,
        );
      },
    );
  }
}

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mvp_compy/core/constants/app_strings.dart';
import 'package:mvp_compy/core/routes/app_router.dart';
import 'package:mvp_compy/features/auth/data/datasources/auth_remote_datasource.dart';
import 'package:mvp_compy/features/auth/domain/entities/auth_user.dart';
import 'package:mvp_compy/features/auth/presentation/pages/login_page.dart';
import 'package:mvp_compy/features/auth/presentation/pages/signup_page.dart';
import 'package:mvp_compy/features/auth/presentation/providers/auth_providers.dart';

/// Só o login por e-mail e o envio da redefinição têm corpo.
class _FakeDataSource implements AuthRemoteDataSource {
  final List<String> resetsSent = <String>[];
  Object? resetError;

  @override
  Future<AuthUser> signInWithEmail({required String email, required String password}) =>
      Future<AuthUser>.error(FirebaseAuthException(code: 'invalid-credential'));

  @override
  Future<void> sendPasswordResetEmail(String email) async {
    if (resetError != null) throw resetError!;
    resetsSent.add(email);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

/// Texto de todos os campos da tela, na ordem.
List<String> _fieldTexts(WidgetTester tester) => tester
    .widgetList<EditableText>(find.byType(EditableText))
    .map((EditableText e) => e.controller.text)
    .toList();

void main() {
  late _FakeDataSource dataSource;

  setUp(() => dataSource = _FakeDataSource());

  group('AuthController.sendPasswordResetEmail', () {
    ProviderContainer container() => ProviderContainer(
          overrides: <Override>[authRemoteDataSourceProvider.overrideWithValue(dataSource)],
        );

    test('envia pelo datasource', () async {
      await container().read(authControllerProvider.notifier).sendPasswordResetEmail('ana@x.com');
      expect(dataSource.resetsSent, <String>['ana@x.com']);
    });

    test('user-not-found conta como enviado, para não revelar a conta', () async {
      dataSource.resetError = FirebaseAuthException(code: 'user-not-found');
      await container().read(authControllerProvider.notifier).sendPasswordResetEmail('ana@x.com');
    });

    test('too-many-requests e falta de conexão têm mensagem própria', () async {
      for (final (String code, String message) in <(String, String)>[
        ('too-many-requests', AppStrings.authErrorTooManyRequests),
        ('network-request-failed', 'Sem conexão com a internet.'),
      ]) {
        dataSource.resetError = FirebaseAuthException(code: code);
        await expectLater(
          container().read(authControllerProvider.notifier).sendPasswordResetEmail('ana@x.com'),
          throwsA(predicate((Object e) => firebaseAuthErrorMessage(e) == message)),
        );
      }
    });
  });

  group('LoginPage', () {
    Widget app() => ProviderScope(
          overrides: <Override>[authRemoteDataSourceProvider.overrideWithValue(dataSource)],
          child: MaterialApp.router(
            routerConfig: GoRouter(
              initialLocation: AppRoutes.login,
              routes: <RouteBase>[
                GoRoute(path: AppRoutes.login, builder: (_, __) => const LoginPage()),
                GoRoute(
                  path: AppRoutes.signup,
                  builder: (_, GoRouterState state) =>
                      SignupPage(initialEmail: state.extra as String?),
                ),
              ],
            ),
          ),
        );

    Future<void> tapText(WidgetTester tester, String text) async {
      await tester.ensureVisible(find.text(text).last);
      await tester.tap(find.text(text).last);
      await tester.pumpAndSettle();
    }

    Future<void> openEmailForm(WidgetTester tester) async {
      await tester.pumpWidget(app());
      // O AuthController nasce carregando, com os botões desligados.
      await tester.pumpAndSettle();
      await tapText(tester, AppStrings.authLoginWithEmail);
    }

    Future<void> failLogin(WidgetTester tester) async {
      await openEmailForm(tester);
      await tester.enterText(find.byType(EditableText).at(0), 'ana@x.com');
      await tester.enterText(find.byType(EditableText).at(1), 'senha123');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
    }

    testWidgets('credencial recusada mostra o aviso com as duas saídas', (WidgetTester tester) async {
      await failLogin(tester);

      expect(find.text(AppStrings.authErrorInvalidCredential), findsOneWidget);
      expect(find.text(AppStrings.authCreateAccountWithEmail), findsOneWidget);
      // O link fixo e o do aviso.
      expect(find.text(AppStrings.authForgotPassword), findsNWidgets(2));
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('o aviso some quando o e-mail muda', (WidgetTester tester) async {
      await failLogin(tester);
      await tester.enterText(find.byType(EditableText).at(0), 'bia@x.com');
      await tester.pump();

      expect(find.text(AppStrings.authErrorInvalidCredential), findsNothing);
    });

    testWidgets('"Criar conta com este e-mail" leva só o e-mail ao cadastro', (WidgetTester tester) async {
      await failLogin(tester);
      await tapText(tester, AppStrings.authCreateAccountWithEmail);

      expect(find.byType(SignupPage), findsOneWidget);
      expect(_fieldTexts(tester).where((String t) => t.isNotEmpty), <String>['ana@x.com']);
    });

    testWidgets('"Esqueci minha senha" com e-mail válido só confirma e envia', (WidgetTester tester) async {
      await openEmailForm(tester);
      await tester.enterText(find.byType(EditableText).at(0), 'ana@x.com');
      await tapText(tester, AppStrings.authForgotPassword);

      expect(find.text(AppStrings.authResetConfirm('ana@x.com')), findsOneWidget);
      await tapText(tester, AppStrings.authResetSend);

      expect(dataSource.resetsSent, <String>['ana@x.com']);
      expect(find.text(AppStrings.authResetSent), findsOneWidget);
    });

    testWidgets('"Esqueci minha senha" sem e-mail pede o e-mail antes', (WidgetTester tester) async {
      await openEmailForm(tester);
      await tapText(tester, AppStrings.authForgotPassword);

      expect(find.text(AppStrings.authResetAskEmail), findsOneWidget);
      await tapText(tester, AppStrings.authResetSend);
      expect(dataSource.resetsSent, isEmpty);

      await tester.enterText(
        find.descendant(of: find.byType(AlertDialog), matching: find.byType(EditableText)),
        'bia@x.com',
      );
      await tapText(tester, AppStrings.authResetSend);

      expect(dataSource.resetsSent, <String>['bia@x.com']);
      expect(find.text(AppStrings.authResetSent), findsOneWidget);
    });
  });

  testWidgets('SignupPage pelo caminho de sempre abre vazia', (WidgetTester tester) async {
    await tester.pumpWidget(const ProviderScope(child: MaterialApp(home: SignupPage())));

    expect(_fieldTexts(tester).every((String t) => t.isEmpty), isTrue);
  });
}

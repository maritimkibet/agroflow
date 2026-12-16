/// Build-time secret injection.
///
/// This file intentionally contains NO secret values and is safe to commit.
/// Real values are passed at build/CI time with `--dart-define`, e.g.:
///   flutter build apk --dart-define=GEMINI_API_KEY=xxx
/// Environment variables are the single source of truth for secrets.
class Secrets {
  static const String openAIKey = String.fromEnvironment('OPENAI_API_KEY');
  static const String firebaseKey = String.fromEnvironment('FIREBASE_API_KEY');
  static const String metaApiKey = String.fromEnvironment('META_API_KEY');

  static const String makeWebhookUrl =
      String.fromEnvironment('MAKE_WEBHOOK_URL');
  static const String webhookSecret =
      String.fromEnvironment('MAKE_WEBHOOK_SECRET');

  static const String openWeatherApiKey =
      String.fromEnvironment('OPENWEATHER_API_KEY');
  static const String geminiApiKey =
      String.fromEnvironment('GEMINI_API_KEY');
  static const String visionApiKey =
      String.fromEnvironment('VISION_API_KEY');
  static const String adminInitialPassword =
      String.fromEnvironment('ADMIN_INITIAL_PASSWORD');
}

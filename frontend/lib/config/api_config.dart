class ApiConfig {
  // Production backend hosted on Vercel.
  static const String baseUrl = 'https://driveguard-backend.vercel.app';

  static const String healthEndpoint = '/health';

  static String get healthUrl => '$baseUrl$healthEndpoint';
}

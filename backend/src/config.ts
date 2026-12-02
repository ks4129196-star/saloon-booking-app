import 'dotenv/config';
import { z } from 'zod';

const optional = z
  .string()
  .optional()
  .transform((value) => (value && value.trim() !== '' ? value.trim() : undefined));

const schema = z.object({
  NODE_ENV: z.enum(['development', 'test', 'production']).default('development'),
  PORT: z.coerce.number().int().positive().default(4000),
  DATABASE_URL: z.string().min(1, 'DATABASE_URL is required'),
  PHONE_DEFAULT_COUNTRY_CODE: z.string().regex(/^\d{1,3}$/).default('91'),
  JWT_SECRET: z.string().min(32, 'JWT_SECRET must be at least 32 characters'),
  CODE_SECRET: z.string().min(32, 'CODE_SECRET must be at least 32 characters'),
  CORS_ORIGINS: z.string().default(''),

  SMTP_HOST: optional,
  SMTP_PORT: z.coerce.number().int().positive().default(465),
  SMTP_USER: optional,
  SMTP_PASSWORD: optional,
  MAIL_FROM: z.string().default('Salon Finder <no-reply@example.com>'),

  RAZORPAY_KEY_ID: optional,
  RAZORPAY_KEY_SECRET: optional,
  RAZORPAY_WEBHOOK_SECRET: optional,

  WHATSAPP_ACCESS_TOKEN: optional,
  WHATSAPP_PHONE_NUMBER_ID: optional,
  WHATSAPP_API_VERSION: z.string().default('v23.0'),
  WHATSAPP_CUSTOMER_TEMPLATE: z.string().default('booking_confirmation'),
  WHATSAPP_TEMPLATE_LANGUAGE: z.string().default('en'),
  WHATSAPP_DEFAULT_COUNTRY_CODE: z.string().regex(/^\d{1,3}$/).default('91'),

  // Pilot only: in production without SMTP, print sign-up and login codes in
  // the server log (which only the owner can read) instead of refusing to
  // start. Real customers can't sign up this way; set up SMTP before launch.
  LOGIN_CODES_IN_LOG: z
    .string()
    .optional()
    .transform((value) => value?.trim().toLowerCase() === 'true'),

  ANTHROPIC_API_KEY: optional,
  ANTHROPIC_MODEL: z.string().default('claude-opus-5-5'),
});

const parsed = schema.safeParse(process.env);
if (!parsed.success) {
  const problems = parsed.error.issues
    .map((issue) => `  ${issue.path.join('.')}: ${issue.message}`)
    .join('\n');
  throw new Error(`Invalid environment configuration:\n${problems}`);
}

const env = parsed.data;

if (env.NODE_ENV === 'production' && !env.SMTP_HOST && !env.LOGIN_CODES_IN_LOG) {
  throw new Error(
    'SMTP_HOST must be set in production so codes can be emailed. ' +
      '(For a private test deployment only, LOGIN_CODES_IN_LOG=true prints them in the server log instead.)',
  );
}
if (env.NODE_ENV === 'production' && !env.SMTP_HOST) {
  console.warn('WARNING: SMTP is not set. Login codes are printed in this log; customers cannot sign up themselves.');
}

const hasWhatsAppAccessToken = Boolean(env.WHATSAPP_ACCESS_TOKEN);
const hasWhatsAppPhoneNumberId = Boolean(env.WHATSAPP_PHONE_NUMBER_ID);
if (hasWhatsAppAccessToken !== hasWhatsAppPhoneNumberId) {
  throw new Error('Set both WHATSAPP_ACCESS_TOKEN and WHATSAPP_PHONE_NUMBER_ID to enable WhatsApp.');
}
export const config = {
  env: env.NODE_ENV,
  isProduction: env.NODE_ENV === 'production',
  port: env.PORT,
  databaseUrl: env.DATABASE_URL,
  phoneDefaultCountryCode: env.PHONE_DEFAULT_COUNTRY_CODE,
  jwtSecret: env.JWT_SECRET,
  codeSecret: env.CODE_SECRET,
  corsOrigins: env.CORS_ORIGINS.split(',')
    .map((origin) => origin.trim())
    .filter(Boolean),
  smtp: env.SMTP_HOST
    ? {
        host: env.SMTP_HOST,
        port: env.SMTP_PORT,
        user: env.SMTP_USER,
        password: env.SMTP_PASSWORD,
      }
    : undefined,
  mailFrom: env.MAIL_FROM,
  razorpay:
    env.RAZORPAY_KEY_ID && env.RAZORPAY_KEY_SECRET
      ? {
          keyId: env.RAZORPAY_KEY_ID,
          keySecret: env.RAZORPAY_KEY_SECRET,
          webhookSecret: env.RAZORPAY_WEBHOOK_SECRET,
        }
      : undefined,
  whatsapp:
    hasWhatsAppAccessToken && hasWhatsAppPhoneNumberId
      ? {
          accessToken: env.WHATSAPP_ACCESS_TOKEN!,
          phoneNumberId: env.WHATSAPP_PHONE_NUMBER_ID!,
          apiVersion: env.WHATSAPP_API_VERSION,
          customerTemplate: env.WHATSAPP_CUSTOMER_TEMPLATE,
          templateLanguage: env.WHATSAPP_TEMPLATE_LANGUAGE,
          defaultCountryCode: env.WHATSAPP_DEFAULT_COUNTRY_CODE,
        }
      : undefined,
  anthropic: env.ANTHROPIC_API_KEY
    ? { apiKey: env.ANTHROPIC_API_KEY, model: env.ANTHROPIC_MODEL }
    : undefined,
} as const;

export type Config = typeof config;

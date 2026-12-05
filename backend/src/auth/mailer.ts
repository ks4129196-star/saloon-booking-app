import nodemailer, { type Transporter } from 'nodemailer';

import { config } from '../config.js';
import { CodePurpose } from '../generated/prisma/enums.js';

export interface Mailer {
  sendCode(to: string, code: string, purpose: CodePurpose): Promise<void>;
  sendStaffInvitation(to: string, salonName: string): Promise<void>;
}

/** Sends codes over SMTP (Resend, Brevo, Gmail, ...). */
class SmtpMailer implements Mailer {
  private readonly transport: Transporter;

  constructor(smtp: NonNullable<typeof config.smtp>) {
    this.transport = nodemailer.createTransport({
      host: smtp.host,
      port: smtp.port,
      secure: smtp.port === 465,
      auth: smtp.user ? { user: smtp.user, pass: smtp.password } : undefined,
    });
  }

  async sendCode(to: string, code: string, purpose: CodePurpose) {
    const subject =
      purpose === CodePurpose.signup ? 'Confirm your Salon Finder account' : 'Your Salon Finder login code';
    const intro =
      purpose === CodePurpose.signup ? 'Your verification code is:' : 'Your login code is:';
    await this.transport.sendMail({
      from: config.mailFrom,
      to,
      subject,
      text: `${intro} ${code}\n\nIt expires in 10 minutes. If you did not request it, ignore this email.`,
      html:
        `<p>${intro}</p>` +
        `<p style="font-size:28px;font-weight:700;letter-spacing:6px">${code}</p>` +
        '<p>It expires in 10 minutes. If you did not request it, ignore this email.</p>',
    });
  }

  async sendStaffInvitation(to: string, salonName: string) {
    const safeSalonName = salonName.replace(/[&<>"']/g, (character) => ({
      '&': '&amp;',
      '<': '&lt;',
      '>': '&gt;',
      '"': '&quot;',
      "'": '&#39;',
    })[character]!);
    const instructions =
      `You have been invited to join ${salonName} as a staff member. ` +
      'Open Salon Finder, sign up as a customer or sign in with this email address, and verify it. ' +
      'Your staff access will activate automatically after verification. ' +
      'If you were not expecting this invitation, you can ignore this email.';
    const htmlInstructions =
      `You have been invited to join ${safeSalonName} as a staff member. ` +
      'Open Salon Finder, sign up as a customer or sign in with this email address, and verify it. ' +
      'Your staff access will activate automatically after verification. ' +
      'If you were not expecting this invitation, you can ignore this email.';
    await this.transport.sendMail({
      from: config.mailFrom,
      to,
      subject: 'Salon Finder staff invitation',
      text: instructions,
      html: `<p>${htmlInstructions}</p>`,
    });
  }
}

/** Without SMTP (development, or a pilot with LOGIN_CODES_IN_LOG): prints codes to the server log. */
class ConsoleMailer implements Mailer {
  async sendCode(to: string, code: string, purpose: CodePurpose) {
    console.log(`[dev mail] ${purpose} code for ${to}: ${code}`);
  }

  async sendStaffInvitation(to: string, salonName: string) {
    console.log(`[dev mail] staff invitation for ${to} to join ${salonName}`);
  }
}

let mailer: Mailer = config.smtp ? new SmtpMailer(config.smtp) : new ConsoleMailer();

export const getMailer = () => mailer;

/** Tests swap in a mailer that records outgoing mail. */
export const setMailer = (replacement: Mailer) => {
  mailer = replacement;
};

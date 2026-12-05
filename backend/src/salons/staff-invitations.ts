import { prisma } from '../db.js';
import { Prisma } from '../generated/prisma/client.js';
import { Role } from '../generated/prisma/enums.js';

let warnedAboutMissingInvitationTable = false;

/**
 * Verifying an invited email accepts all its pending salon invitations.
 * The email verification proves control of the address before staff access
 * is granted.
 */
export async function acceptPendingStaffInvitations(userId: string, email: string) {
  try {
    return await prisma.$transaction(async (tx) => {
      const user = await tx.user.findUniqueOrThrow({ where: { id: userId } });
      if (user.role !== Role.customer && user.role !== Role.staff) return user;

      const invitations = await tx.staffInvitation.findMany({
        where: { email },
        select: { salonId: true },
      });
      if (invitations.length === 0) return user;

      await tx.salonStaff.createMany({
        data: invitations.map(({ salonId }) => ({ salonId, userId })),
        skipDuplicates: true,
      });
      await tx.staffInvitation.deleteMany({ where: { email } });
      return user.role === Role.staff
        ? user
        : tx.user.update({ where: { id: userId }, data: { role: Role.staff } });
    });
  } catch (error) {
    if (
      error instanceof Prisma.PrismaClientKnownRequestError &&
      error.code === 'P2021' &&
      error.meta?.modelName === 'StaffInvitation'
    ) {
      if (!warnedAboutMissingInvitationTable) {
        console.error(
          'Staff invitations are unavailable because public.staff_invitations does not exist. ' +
            'Apply the pending Prisma migration with npm run db:deploy.',
        );
        warnedAboutMissingInvitationTable = true;
      }
      return null;
    }
    throw error;
  }
}

// roomy <megabytes> <user> <program> [arguments]: starts a background service with more memory than iOS gives one by default.
// That default (18 MB) is less than the brain needs now and then, and iOS then kills it in the middle of a question. Start as root.
// (On iOS 16 the number itself is lost when the program starts, and what remains is no service limit at all, which is fine here.)
#include <errno.h>
#include <grp.h>
#include <pwd.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
int memorystatus_control(uint32_t command, int32_t pid, uint32_t flags, void *buffer, size_t size);   // from XNU's kern_memorystatus.h
enum { SET_TASK_LIMIT = 6 };   // MEMORYSTATUS_CMD_SET_JETSAM_TASK_LIMIT, in megabytes
int main(int n, char **v) {
    if (n < 4) return fprintf(stderr, "roomy <megabytes> <user> <program> [arguments]\n"), 2;
    struct passwd *who = getpwnam(v[2]);
    if (!who) return fprintf(stderr, "roomy: no user %s\n", v[2]), 2;
    if (memorystatus_control(SET_TASK_LIMIT, getpid(), (uint32_t)atoi(v[1]), NULL, 0)) fprintf(stderr, "roomy: the limit stays as it was: %s\n", strerror(errno));
    if (initgroups(who->pw_name, who->pw_gid) || setgid(who->pw_gid) || setuid(who->pw_uid)) return perror("roomy"), 1;   // the program itself never runs as root
    execv(v[3], v + 3);
    return perror("roomy"), 1;
}

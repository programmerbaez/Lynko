#include <stdint.h>
#include <stdbool.h>
char * _Nonnull mail_start(const char * _Nonnull,uint16_t);
void mail_stop(void);
bool mail_state(uint16_t);
char * _Nonnull run_job(const char * _Nonnull,const char * _Nonnull,const char * _Nonnull,uint16_t,int32_t,const char * _Nonnull);
void release_reply(char * _Nonnull);
bool job_state(uint16_t,bool);
char * _Nonnull shutdown_jobs(void);
char * _Nonnull debug_action(const char * _Nonnull);
char * _Nonnull job_snapshot(void);

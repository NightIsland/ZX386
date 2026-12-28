typedef unsigned long size_t;
char *strcpy(char *d,const char *s){char *r=d;while((*d++=*s++));return r;}
int strcmp(const char *a,const char *b){while(*a&&*a==*b){a++;b++;}return *(unsigned char*)a-*(unsigned char*)b;}
void *memcpy(void *d,const void *s,size_t n){char *a=d;const char *b=s;while(n--)*a++=*b++;return d;}

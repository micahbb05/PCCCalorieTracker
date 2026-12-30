// The learned-burn Kalman filter with every assumption turned into a parameter.
// With the default parameters it reproduces the app's LearnedBurnEngine (checked by parity.py).
// States: 0 trend weight, 1 burn, 2 water, 3 activity share, 4 slow water, 5 lb per hour later (weigh-in time), 6 adaptation, 7 error in 1/calories-per-pound.
#include <math.h>
#include <string.h>
#define N 8
enum {DRIFT, BURN0, WATER, RHO, SCALE, TREND, UNKNOWN, CPP, SHARE, SHARE_SD, INTAKE_ERR, CARB, CLIP, DIFFUSE, SLOW, SLOWRHO,
      STUDENT, ADAPT, FAR_ERR, AT, ATTAU, HOUR, TEF, HOUR_SD, AT_SD, CPP_SD, PARTIAL, FATK, FATB, CMIX, START, NP};

static void sym(double P[N][N]) { for (int i=0;i<N;i++) for (int j=0;j<i;j++) P[i][j]=P[j][i]=.5*(P[i][j]+P[j][i]); }

// in: rest,act,intake,dig,carbs,lb,hours later than 8am (NaN when missing). out per day (state for the morning after): W,B,U,share,slow,varB,base,avgBurn,ok
// pred per day: innovation, its variance (NaN when no weigh-in)
void run(int n, const double *in, const double *p, double *out, double *pred) {
    double x[N]={0}, P[N][N]={{0}};
    double c=p[CPP], digs[28], cnt[28], act28[28]; int nk=0, nw=0, started=0;
    double b0=0; int k0=0;
    for (int i=0;i<n && k0<14;i++) { const double *r=in+7*i; if (isnan(r[0])||isnan(r[2])) continue;
        b0+=(p[START]>0?r[0]*(p[START]-1)-r[1]*p[SHARE]:r[0]*.4+r[1]*(.5-p[SHARE]))-r[3]*p[TEF]; k0++; }
    if (k0) b0/=k0;
    double carbAvg=NAN, carbPrev=0, inAvg=NAN, adaptVar=1, ema=0, ref=0; int ne=0;
    double wv=p[WATER]*p[WATER], sv=p[SCALE]*p[SCALE], slv=p[SLOW]*p[SLOW];
    for (int i=0;i<n;i++) {
        const double *r=in+7*i; double *o=out+11*i;
        int known=!isnan(r[0])&&!isnan(r[2]);
        // far less than usual looks like a day that was only partly logged
        if (known && p[PARTIAL]>0 && ne>=14 && r[2]<p[PARTIAL]*ema) known=0;
        int hasW=!isnan(r[5]);
        pred[2*i]=pred[2*i+1]=NAN;
        if (!started && hasW) {
            started=1; x[0]=r[5]; x[1]=b0; x[2]=0; x[3]=p[SHARE]; x[4]=0;
            P[0][0]=p[DIFFUSE]>0?p[DIFFUSE]*p[DIFFUSE]:wv+sv; P[1][1]=p[BURN0]*p[BURN0]; P[2][2]=wv; P[3][3]=p[SHARE_SD]*p[SHARE_SD]; P[4][4]=slv; x[5]=p[HOUR]; P[5][5]=p[HOUR_SD]*p[HOUR_SD]; x[6]=p[AT]; P[6][6]=p[AT_SD]*p[AT_SD]; x[7]=0; P[7][7]=p[CPP_SD]*p[CPP_SD];
        }
        if (hasW) nw++;
        if (known) { digs[nk%28]=r[3]*p[TEF]; cnt[nk%28]=r[0]; act28[nk%28]=r[1]; nk++; }
        if (started) {
            if (hasW) {
                double hr=isnan(r[6])?0:fmax(-3,fmin(3,r[6])), h[N]={1,0,1,0,1,hr}, Ph[N], S=0, svv=sv;
                for (int a=0;a<N;a++) { Ph[a]=0; for (int b=0;b<N;b++) Ph[a]+=P[a][b]*h[b]; }
                S=svv; for (int a=0;a<N;a++) S+=h[a]*Ph[a];
                double e=r[5]-x[0]-x[2]-x[4]-x[5]*hr-p[CARB]*carbPrev;
                pred[2*i]=e; pred[2*i+1]=S;
                if (p[STUDENT]>0) { // heavier tails: a strange weigh-in is treated as a less exact one
                    double lam=(p[STUDENT]+e*e/S)/(p[STUDENT]+1); if (lam>1) S*=lam;
                } else { double lim=p[CLIP]*sqrt(S); if (e>lim) e=lim; if (e<-lim) e=-lim; }
                for (int a=0;a<N;a++) x[a]+=Ph[a]/S*e;
                for (int a=0;a<N;a++) for (int b=0;b<N;b++) P[a][b]-=Ph[a]*Ph[b]/S;
                sym(P);
                if (p[ADAPT]>0) adaptVar+=p[ADAPT]*(fmin(e*e/S,9)-adaptVar);
            }
            // transition F: W += (intake - rest - share*act - dig - B)/c ; share is a state
            // calories per pound from body fat at the current weight (Forbes), mixed with the fixed value
            if (p[FATK]>0) { double bf=fmin(fmax((p[FATK]*x[0]+p[FATB])/100,.08),.5), fat=bf*x[0]*.45359237, lean=10.4/(10.4+fat);
                c=(1-p[CMIX])*p[CPP]+p[CMIX]*(lean*1816+(1-lean)*9441)*.45359237; }
            double rho=p[RHO], srho=p[SLOWRHO];
            double F[N][N]={{0}}; for (int a=0;a<N;a++) F[a][a]=1; F[2][2]=rho; F[4][4]=srho;
            double q=0;
            if (known) {
                double bal=r[2]-r[0]-x[3]*r[1]-r[3]*p[TEF]-x[1]-x[6]*(ema-ref), g=(1+x[7])/c;
                x[0]+=bal*g;
                F[0][1]=-g; F[0][3]=-r[1]*g; F[0][6]=-(ema-ref)*g; F[0][7]=bal/c;
                double inerr=p[INTAKE_ERR]*r[2];
                if (!isnan(inAvg)) { double far=fabs(r[2]-inAvg)-300; if (far>0) inerr=sqrt(inerr*inerr+p[FAR_ERR]*p[FAR_ERR]*far*far); }
                q+=inerr*inerr/(c*c);
                inAvg=isnan(inAvg)?r[2]:inAvg+.07*(r[2]-inAvg);
            } else q+=p[UNKNOWN]*p[UNKNOWN]/(c*c);
            x[2]*=rho; x[4]*=srho;
            // carbs: yesterday's carbs against the recent usual hold or release water
            if (!isnan(r[4])) { double d=isnan(carbAvg)?0:r[4]-carbAvg; carbPrev=.5*carbPrev+.5*d/100; carbAvg=isnan(carbAvg)?r[4]:carbAvg+.05*(r[4]-carbAvg); }
            else carbPrev*=.5;
            double T[N][N]={{0}},Q[N][N]={{0}};
            for (int a=0;a<N;a++) for (int b=0;b<N;b++) for (int k=0;k<N;k++) T[a][b]+=F[a][k]*P[k][b];
            for (int a=0;a<N;a++) for (int b=0;b<N;b++) for (int k=0;k<N;k++) Q[a][b]+=T[a][k]*F[b][k];
            memcpy(P,Q,sizeof P);
            P[0][0]+=q+p[TREND]*p[TREND];
            P[2][2]+=wv*(1-rho*rho); P[4][4]+=slv*(1-srho*srho);
            double drift=p[DRIFT]*p[DRIFT]; if (p[ADAPT]>0) drift*=fmin(fmax(adaptVar,.25),4);
            P[1][1]+=drift; 
            sym(P);
        }
        if (known) { // the first two weeks set the reference
            if (ne<14) { ref=(ref*ne+r[2])/(ne+1); ema=ref; } else ema+=(r[2]-ema)/p[ATTAU]; ne++; }
        int m=nk<28?nk:28; double ad=0,ac=0,ar=0; for (int k=0;k<m;k++) {ad+=digs[k];ac+=act28[k];ar+=cnt[k];}
        if (m) {ad/=m;ac/=m;ar/=m;}
        o[0]=x[0];o[1]=x[1];o[2]=x[2];o[3]=x[3];o[4]=x[4];
        o[5]=P[1][1]+2*ac*P[1][3]+ac*ac*P[3][3];
        double at=(started?x[6]:p[AT])*(ema-ref); o[6]=x[1]+ad+at; o[7]=ar+x[3]*ac+x[1]+ad+at; o[10]=started?x[6]:p[AT]; o[8]=nk>=14&&nw>=8&&started; o[9]=ema;
    }
}

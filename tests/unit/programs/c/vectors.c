#include <stdio.h>
#include <string.h>
#include <emmintrin.h>

static unsigned long sum = 1469598103934665603ul, state = 88172645463325252ul;
static unsigned long next(void) { state ^= state << 13; state ^= state >> 7; return state ^= state << 17; }
static void note(__m128i v) {
  unsigned long part[2];
  _mm_storeu_si128((__m128i *)part, v);
  sum = (sum ^ part[0]) * 1099511628211ul;
  sum = (sum ^ part[1]) * 1099511628211ul;
}
static void number(long v) { sum = (sum ^ (unsigned long)v) * 1099511628211ul; }
static void tell(const char *what) { printf("%s %lx\n", what, sum); }
#define I(op) note(_mm_##op(a, b));
#define N(op) note(_mm_##op(a, n));
#define S(op) note(_mm_castps_si128(_mm_##op##_ps(x, y)));
#define D(op) note(_mm_castpd_si128(_mm_##op##_pd(p, q)));
#define SS(op) note(_mm_castps_si128(_mm_##op##_ss(x, y)));
#define SD(op) note(_mm_castpd_si128(_mm_##op##_sd(p, q)));

static void whole(void) {
  for (int i = 0; i < 40; i++) {
    unsigned long r[] = {next(), next(), next(), next()};
    __m128i a = _mm_loadu_si128((__m128i *)r), b = _mm_loadu_si128((__m128i *)(r + 2));
    if (i % 4 == 0) b = _mm_unpacklo_epi8(a, b);
    int n = i % 3 ? i : i * 3 + 1;
    I(add_epi8) I(add_epi16) I(add_epi32) I(add_epi64) I(sub_epi8) I(sub_epi16) I(sub_epi32) I(sub_epi64) I(adds_epi8) I(adds_epi16) I(adds_epu8) I(adds_epu16) I(subs_epi8) I(subs_epi16) I(subs_epu8) I(subs_epu16) I(avg_epu8) I(avg_epu16) I(max_epi16) I(min_epi16) I(max_epu8) I(min_epu8) I(mullo_epi16) I(mulhi_epi16) I(mulhi_epu16) I(mul_epu32) I(madd_epi16) I(sad_epu8) I(and_si128) I(or_si128) I(xor_si128) I(andnot_si128) I(cmpeq_epi8) I(cmpeq_epi16) I(cmpeq_epi32) I(cmpgt_epi8) I(cmpgt_epi16) I(cmpgt_epi32) I(cmplt_epi8) I(cmplt_epi16) I(cmplt_epi32) I(unpacklo_epi8) I(unpackhi_epi8) I(unpacklo_epi16) I(unpackhi_epi16) I(unpacklo_epi32) I(unpackhi_epi32) I(unpacklo_epi64) I(unpackhi_epi64) I(packs_epi16) I(packs_epi32) I(packus_epi16)
    N(slli_epi16) N(slli_epi32) N(slli_epi64) N(srli_epi16) N(srli_epi32) N(srli_epi64) N(srai_epi16) N(srai_epi32)
    { __m128i c = b; b = _mm_cvtsi32_si128(n); I(sll_epi16) I(sll_epi32) I(sll_epi64) I(srl_epi16) I(srl_epi32) I(srl_epi64) I(sra_epi16) I(sra_epi32) b = c; }
    note(_mm_slli_si128(a, 5)); note(_mm_srli_si128(a, 3)); note(_mm_slli_si128(a, 16));
    note(_mm_shuffle_epi32(a, 0x1b)); note(_mm_shufflelo_epi16(a, 0x93)); note(_mm_shufflehi_epi16(a, 0x4e));
    number(_mm_movemask_epi8(a)); number(_mm_extract_epi16(a, 6)); note(_mm_insert_epi16(a, n, 3)); note(_mm_move_epi64(a));
    number(_mm_cvtsi128_si32(a)); number(_mm_cvtsi128_si64(a));
  }
  tell("integers");
}

static void real(void) {
  static const float some[] = {0, -0.0f, 1, -1, 2.5f, 3.5f, -2.5f, 1e10f, -1e10f, 0.1f, 1e-20f, __builtin_inff()};
  static const double more[] = {0, -0.0, 1, -1, 2.5, 3.5, -2.5, 1e10, -1e10, 0.1, 1e200, -__builtin_inf()};
  for (int i = 0; i < 40; i++) {
    float f[8];
    double d[4];
    for (int k = 0; k < 8; k++) f[k] = i & 1 ? some[next() % 12] : (int)next() / 65536.0f;
    for (int k = 0; k < 4; k++) d[k] = i & 1 ? more[next() % 12] : (int)next() / 65536.0;
    __m128 x = _mm_loadu_ps(f), y = _mm_loadu_ps(f + 4);
    __m128d p = _mm_loadu_pd(d), q = _mm_loadu_pd(d + 2);
    x = _mm_add_ps(x, _mm_set1_ps(0.5f));
    S(min) S(max) S(and) S(or) S(xor) S(andnot) S(cmpeq) S(cmplt) S(cmple) S(cmpgt) S(cmpge) S(cmpneq) S(cmpnlt) S(cmpnle) S(cmpngt) S(cmpnge) S(cmpord) S(cmpunord) S(unpacklo) S(unpackhi)
    D(min) D(max) D(and) D(or) D(xor) D(andnot) D(cmpeq) D(cmplt) D(cmple) D(cmpgt) D(cmpge) D(cmpneq) D(cmpnlt) D(cmpnle) D(cmpngt) D(cmpnge) D(cmpord) D(cmpunord) D(unpacklo) D(unpackhi)
    SS(min) SS(max) SS(cmpeq) SS(cmplt) SS(cmple) SS(cmpgt) SS(cmpge) SS(cmpneq) SS(cmpnlt) SS(cmpnle) SS(cmpngt) SS(cmpnge) SS(cmpord) SS(cmpunord) SS(move)
    SD(min) SD(max) SD(cmpeq) SD(cmplt) SD(cmple) SD(cmpgt) SD(cmpge) SD(cmpneq) SD(cmpnlt) SD(cmpnle) SD(cmpngt) SD(cmpnge) SD(cmpord) SD(cmpunord) SD(move)
    if (!(i & 1)) { S(add) S(sub) S(mul) D(add) D(sub) D(mul) SS(add) SS(sub) SS(mul) SD(add) SD(sub) SD(mul) S(div) SD(div) }
    number((_mm_comieq_ss(x, y) << 0) + (_mm_comilt_ss(x, y) << 1) + (_mm_comile_ss(x, y) << 2) + (_mm_comigt_ss(x, y) << 3) + (_mm_comige_ss(x, y) << 4) + (_mm_comineq_ss(x, y) << 5) + (_mm_ucomieq_ss(x, y) << 6) + (_mm_ucomilt_ss(x, y) << 7) + (_mm_ucomile_ss(x, y) << 8) + (_mm_ucomigt_ss(x, y) << 9) + (_mm_ucomige_ss(x, y) << 10) + (_mm_ucomineq_ss(x, y) << 11));
    number((_mm_comieq_sd(p, q) << 0) + (_mm_comilt_sd(p, q) << 1) + (_mm_comile_sd(p, q) << 2) + (_mm_comigt_sd(p, q) << 3) + (_mm_comige_sd(p, q) << 4) + (_mm_comineq_sd(p, q) << 5) + (_mm_ucomieq_sd(p, q) << 6) + (_mm_ucomilt_sd(p, q) << 7) + (_mm_ucomile_sd(p, q) << 8) + (_mm_ucomigt_sd(p, q) << 9) + (_mm_ucomige_sd(p, q) << 10) + (_mm_ucomineq_sd(p, q) << 11));
    note(_mm_castps_si128(_mm_shuffle_ps(x, y, 0x39))); note(_mm_castpd_si128(_mm_shuffle_pd(p, q, 2)));
    note(_mm_castps_si128(_mm_movehl_ps(x, y))); note(_mm_castps_si128(_mm_movelh_ps(x, y)));
    note(_mm_cvtps_epi32(x)); note(_mm_cvttps_epi32(x)); note(_mm_cvtpd_epi32(p)); note(_mm_cvttpd_epi32(p));
    note(_mm_castps_si128(_mm_cvtepi32_ps(_mm_castps_si128(x)))); note(_mm_castpd_si128(_mm_cvtepi32_pd(_mm_castps_si128(x))));
    note(_mm_castpd_si128(_mm_cvtps_pd(x))); note(_mm_castps_si128(_mm_cvtpd_ps(p)));
    number(_mm_cvtss_si32(x)); number(_mm_cvttss_si32(x)); number(_mm_cvtsd_si64(p)); number(_mm_cvttsd_si64(p));
    note(_mm_castps_si128(_mm_cvtsi32_ss(x, i))); note(_mm_castpd_si128(_mm_cvtsi64_sd(p, -i)));
    note(_mm_castps_si128(_mm_cvtsd_ss(x, q))); note(_mm_castpd_si128(_mm_cvtss_sd(p, y)));
    number(_mm_movemask_ps(x)); number(_mm_movemask_pd(p));
    note(_mm_castps_si128(_mm_sqrt_ps(_mm_and_ps(x, _mm_castsi128_ps(_mm_set1_epi32(0x7fffffff))))));
    note(_mm_castpd_si128(_mm_sqrt_sd(p, _mm_set1_pd(i))));
    _mm_storeh_pd(d, p); _mm_storel_pd(d + 1, q); _mm_storeh_pi((__m64 *)f, x); _mm_stream_ps((float *)&y, x); _mm_sfence();
    note(_mm_castpd_si128(_mm_loadh_pd(p, d + 1))); note(_mm_castps_si128(_mm_loadl_pi(y, (__m64 *)f)));
  }
  tell("reals");
}

typedef int Four __attribute__((vector_size(16)));
typedef unsigned char Bytes __attribute__((vector_size(16)));

int main(void) {
  whole();
  real();
  Four v = {1, -2, 3, -4}, w = v * 3 + 1, less = v < w, back = __builtin_shuffle(v, (Four){3, 2, 1, 0});
  w[2] += 5;
  w -= -v;
  Bytes b = (Bytes)v >> 1;
  printf("%d %d %d %d, %d %d, %d %d, %d %d\n", w[0], w[1], w[2], w[3], less[0], less[1], back[0], (~back)[3], b[0], b[7]);
  return 0;
}

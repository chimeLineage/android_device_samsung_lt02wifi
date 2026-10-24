/*
 * hwbench: quanto custa na GPU do kernel 6.6 (GC1000 pelo etnaviv) cada peca de um quadro do Android.
 *
 * Um quadro de rolagem passa por: o app desenha na base tiled do buffer da janela (um GraphicBuffer
 * linear importado) e a base volta pro buffer linear no flush; o SurfaceFlinger importa esse buffer,
 * copia o linear pra uma base tiled pra poder amostrar (o GC1000 nao amostra linear) e compoe a tela
 * girada 270 graus no alvo, outro buffer importado que tambem volta pro linear. Cada caso abaixo
 * repete uma peca com glFinish no fim e da a mediana de 15 rodadas, em ms:
 *   desenho_comum      quad de tela cheia numa textura comum (sem importar nada)
 *   desenho_importado  o mesmo num GraphicBuffer importado: soma a volta da base pro linear
 *   amostra_comum      desenha uma textura comum de 600x1024 num alvo comum de 600x1024
 *   amostra_importada  o mesmo amostrando um GraphicBuffer importado: soma a copia linear -> tiled
 *   compoe_reto        textura comum 1024x600 num alvo comum 1024x600
 *   compoe_girado      textura comum 600x1024 num alvo comum 1024x600, girada 270 graus
 *   quadro_sf          o que o SF faz: amostra importada 600x1024, girada, num alvo importado 1024x600
 *   parede_1125x1920   o papel de parede padrao do Lineage (o ImageWallpaper usa o tamanho do bitmap),
 *                      reduzido e girado na tela de 1024x600
 *   parede_600x1024    o mesmo com o bitmap no tamanho que aparece
 *   cortina            parede 1125x1920 + launcher + cortina, as duas de cima com mistura: o que o SF compoe
 *                      com a cortina aberta sobre a tela inicial
 * Uso (root, no Android do tablet com o kernel 6.6): /data/local/tmp/lt02wifi_hwbench
 * Sai 0 com a tabela, 2 se o EGL ou o gralloc falham.
 */
#define EGL_EGLEXT_PROTOTYPES
#define GL_GLEXT_PROTOTYPES

#include <EGL/egl.h>
#include <EGL/eglext.h>
#include <GLES2/gl2.h>
#include <GLES2/gl2ext.h>
#include <stdio.h>
#include <time.h>
#include <algorithm>
#include <vector>
#include <ui/GraphicBuffer.h>

using android::GraphicBuffer;
using android::sp;

static const int W = 600, H = 1024;  // a janela em pe; a tela e H x W
static EGLDisplay d;

static int erro(const char* onde) {
    fprintf(stderr, "ERRO %s: egl 0x%x gl 0x%x\n", onde, eglGetError(), glGetError());
    return 2;
}

static double agora_ms() {
    timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return t.tv_sec * 1e3 + t.tv_nsec / 1e6;
}

static sp<GraphicBuffer> buffer(int w, int h) {
    return new GraphicBuffer(w, h, android::PIXEL_FORMAT_RGBA_8888,
                             GraphicBuffer::USAGE_HW_TEXTURE | GraphicBuffer::USAGE_HW_RENDER,
                             "lt02wifi_hwbench");
}

static GLuint textura(int w, int h, sp<GraphicBuffer> gb) {
    GLuint t;
    glGenTextures(1, &t);
    glBindTexture(GL_TEXTURE_2D, t);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_NEAREST);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_NEAREST);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
    if (gb != nullptr) {
        static const EGLint ia[] = {EGL_IMAGE_PRESERVED_KHR, EGL_TRUE, EGL_NONE};
        EGLImageKHR img = eglCreateImageKHR(d, EGL_NO_CONTEXT, EGL_NATIVE_BUFFER_ANDROID,
                                            (EGLClientBuffer)gb->getNativeBuffer(), ia);
        if (img == EGL_NO_IMAGE_KHR) return 0;
        glEGLImageTargetTexture2DOES(GL_TEXTURE_2D, img);
    } else {
        std::vector<unsigned> px(w * h, 0xff336699u);
        glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA, w, h, 0, GL_RGBA, GL_UNSIGNED_BYTE, px.data());
    }
    return t;
}

static GLuint alvo(GLuint tex) {
    GLuint f;
    glGenFramebuffers(1, &f);
    glBindFramebuffer(GL_FRAMEBUFFER, f);
    glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, tex, 0);
    return glCheckFramebufferStatus(GL_FRAMEBUFFER) == GL_FRAMEBUFFER_COMPLETE ? f : 0;
}

static GLuint programa() {
    static const char* vs =
        "attribute vec2 p; attribute vec2 c; varying vec2 uv;"
        "void main() { uv = c; gl_Position = vec4(p, 0.0, 1.0); }";
    static const char* fs =
        "precision mediump float; varying vec2 uv; uniform sampler2D t;"
        "void main() { gl_FragColor = texture2D(t, uv); }";
    GLuint pr = glCreateProgram();
    for (int i = 0; i < 2; i++) {
        GLuint sh = glCreateShader(i ? GL_FRAGMENT_SHADER : GL_VERTEX_SHADER);
        glShaderSource(sh, 1, i ? &fs : &vs, nullptr);
        glCompileShader(sh);
        glAttachShader(pr, sh);
    }
    glBindAttribLocation(pr, 0, "p");
    glBindAttribLocation(pr, 1, "c");
    glLinkProgram(pr);
    GLint ok = 0;
    glGetProgramiv(pr, GL_LINK_STATUS, &ok);
    return ok ? pr : 0;
}

// um quad de tela cheia amostrando tex em fbo (vw x vh); girado poe as coordenadas a 270 graus
static void desenha(GLuint fbo, int vw, int vh, GLuint tex, bool girado) {
    static const GLfloat pos[] = {-1, -1, 1, -1, -1, 1, 1, 1};
    static const GLfloat reto[] = {0, 0, 1, 0, 0, 1, 1, 1};
    static const GLfloat gira[] = {1, 0, 1, 1, 0, 0, 0, 1};
    glBindFramebuffer(GL_FRAMEBUFFER, fbo);
    glViewport(0, 0, vw, vh);
    glVertexAttribPointer(0, 2, GL_FLOAT, GL_FALSE, 0, pos);
    glVertexAttribPointer(1, 2, GL_FLOAT, GL_FALSE, 0, girado ? gira : reto);
    glEnableVertexAttribArray(0);
    glEnableVertexAttribArray(1);
    glBindTexture(GL_TEXTURE_2D, tex);
    glDrawArrays(GL_TRIANGLE_STRIP, 0, 4);
}

template <typename F>
static double mede(F f) {
    f();
    glFinish();  // aquece: shader, alocacao das bases
    std::vector<double> t;
    for (int i = 0; i < 15; i++) {
        double t0 = agora_ms();
        f();
        glFinish();
        t.push_back(agora_ms() - t0);
    }
    std::sort(t.begin(), t.end());
    return t[t.size() / 2];
}

int main() {
    d = eglGetDisplay(EGL_DEFAULT_DISPLAY);
    if (!eglInitialize(d, nullptr, nullptr)) return erro("eglInitialize");
    static const EGLint ac[] = {EGL_SURFACE_TYPE, EGL_PBUFFER_BIT, EGL_RENDERABLE_TYPE,
                                EGL_OPENGL_ES2_BIT, EGL_RED_SIZE, 8, EGL_GREEN_SIZE, 8,
                                EGL_BLUE_SIZE, 8, EGL_ALPHA_SIZE, 8, EGL_NONE};
    EGLConfig c;
    EGLint n = 0;
    if (!eglChooseConfig(d, ac, &c, 1, &n) || n < 1) return erro("eglChooseConfig");
    static const EGLint pb[] = {EGL_WIDTH, 1, EGL_HEIGHT, 1, EGL_NONE};
    static const EGLint ca[] = {EGL_CONTEXT_CLIENT_VERSION, 2, EGL_NONE};
    EGLSurface s = eglCreatePbufferSurface(d, c, pb);
    EGLContext ctx = eglCreateContext(d, c, EGL_NO_CONTEXT, ca);
    if (!eglMakeCurrent(d, s, s, ctx)) return erro("eglMakeCurrent");
    GLuint pr = programa();
    if (!pr) return erro("programa");
    glUseProgram(pr);
    glUniform1i(glGetUniformLocation(pr, "t"), 0);

    sp<GraphicBuffer> gb_jan = buffer(W, H), gb_app = buffer(W, H), gb_tela = buffer(H, W);
    for (auto& gb : {gb_jan, gb_app, gb_tela})
        if (gb->initCheck() != android::NO_ERROR) return erro("GraphicBuffer");

    GLuint t_fonte = textura(W, H, nullptr);           // conteudo qualquer
    GLuint t_comum_alvo = textura(W, H, nullptr), f_comum = alvo(t_comum_alvo);
    GLuint t_jan = textura(W, H, gb_jan), f_jan = alvo(t_jan);
    GLuint t_app = textura(W, H, gb_app);
    GLuint t_tela_comum = textura(H, W, nullptr), f_tela_comum = alvo(t_tela_comum);
    GLuint t_fonte_deitada = textura(H, W, nullptr);
    GLuint t_tela = textura(H, W, gb_tela), f_tela = alvo(t_tela);
    if (!t_jan || !t_app || !t_tela || !f_comum || !f_jan || !f_tela_comum || !f_tela)
        return erro("texturas ou alvos");
    // o app escreveu no buffer: a importacao do SF tem conteudo novo a cada uso (patch 0002)
    desenha(f_jan, W, H, t_fonte, false);
    glFinish();

    printf("desenho_comum %.2f\n", mede([&] { desenha(f_comum, W, H, t_fonte, false); }));
    printf("desenho_importado %.2f\n", mede([&] { desenha(f_jan, W, H, t_fonte, false); }));
    printf("amostra_comum %.2f\n", mede([&] { desenha(f_comum, W, H, t_fonte, false); }));
    printf("amostra_importada %.2f\n", mede([&] { desenha(f_comum, W, H, t_app, false); }));
    printf("compoe_reto %.2f\n", mede([&] { desenha(f_tela_comum, H, W, t_fonte_deitada, false); }));
    printf("compoe_girado %.2f\n", mede([&] { desenha(f_tela_comum, H, W, t_fonte, true); }));
    printf("quadro_sf %.2f\n", mede([&] { desenha(f_tela, H, W, t_app, true); }));
    GLuint t_parede = textura(1125, 1920, nullptr);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
    printf("parede_1125x1920 %.2f\n", mede([&] { desenha(f_tela, H, W, t_parede, true); }));
    printf("parede_600x1024 %.2f\n", mede([&] { desenha(f_tela, H, W, t_app, true); }));
    printf("cortina %.2f\n", mede([&] {
        glDisable(GL_BLEND);
        desenha(f_tela, H, W, t_parede, true);
        glEnable(GL_BLEND);
        glBlendFunc(GL_ONE, GL_ONE_MINUS_SRC_ALPHA);
        desenha(f_tela, H, W, t_app, true);
        desenha(f_tela, H, W, t_jan, true);
        glDisable(GL_BLEND);
    }));
    eglMakeCurrent(d, EGL_NO_SURFACE, EGL_NO_SURFACE, EGL_NO_CONTEXT);
    eglTerminate(d);
    return 0;
}

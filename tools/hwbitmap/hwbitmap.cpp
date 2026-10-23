/*
 * hwbitmap: o caminho do bitmap de hardware do HWUI (os icones do launcher) no Mesa do kernel 6.6.
 *
 * O HardwareBitmapUploader do 10 (frameworks/base/libs/hwui/HardwareBitmapUploader.cpp) pede um
 * GraphicBuffer com USAGE_HW_TEXTURE, prende num EGLImage num contexto so dele, escreve os pixels com
 * glTexSubImage2D, espera a fence e solta o EGLImage. Quem desenha o bitmap e o RenderThread, outro
 * contexto, que importa o mesmo buffer e amostra. No etnaviv o buffer linear importado vira uma base
 * tiled com o buffer como "external": se a escrita fica na base, o RenderThread le o buffer em branco
 * e o icone sai transparente (a gaveta do launcher so com os nomes, 23/10).
 *
 * Este teste repete os dois lados no mesmo processo: o contexto A sobe um padrao 64x64 como o
 * uploader, e o contexto B (sem compartilhar nada com o A) importa o buffer, desenha a textura num FBO
 * proprio com amostragem NEAREST e le com glReadPixels. Sai 0 se os 4096 pixels batem, 1 com o
 * primeiro pixel errado, 2 se o EGL ou o gralloc falham antes da comparacao.
 * Uso (root, no Android do tablet com o kernel 6.6): /data/local/tmp/lt02wifi_hwbitmap
 */
#define EGL_EGLEXT_PROTOTYPES
#define GL_GLEXT_PROTOTYPES

#include <EGL/egl.h>
#include <EGL/eglext.h>
#include <GLES2/gl2.h>
#include <GLES2/gl2ext.h>
#include <stdint.h>
#include <stdio.h>
#include <ui/GraphicBuffer.h>

using android::GraphicBuffer;
using android::sp;

static const int N = 64;

static uint32_t esperado(int x, int y) {
    // R = 4x, G = 4y, B = 0x80, A = 0xff, em memoria RGBA (little endian: 0xAABBGGRR)
    return 0xff000000u | (0x80u << 16) | ((uint32_t)(y * 4) << 8) | (uint32_t)(x * 4);
}

static int erro(const char* onde) {
    fprintf(stderr, "ERRO %s: egl 0x%x gl 0x%x\n", onde, eglGetError(), glGetError());
    return 2;
}

static EGLContext contexto(EGLDisplay d, EGLConfig c, EGLSurface* s) {
    static const EGLint pb[] = {EGL_WIDTH, 1, EGL_HEIGHT, 1, EGL_NONE};
    static const EGLint ca[] = {EGL_CONTEXT_CLIENT_VERSION, 2, EGL_NONE};
    *s = eglCreatePbufferSurface(d, c, pb);
    EGLContext ctx = eglCreateContext(d, c, EGL_NO_CONTEXT, ca);
    if (*s == EGL_NO_SURFACE || ctx == EGL_NO_CONTEXT || !eglMakeCurrent(d, *s, *s, ctx))
        return EGL_NO_CONTEXT;
    return ctx;
}

static GLuint textura_da_imagem(EGLImageKHR img) {
    GLuint t;
    glGenTextures(1, &t);
    glBindTexture(GL_TEXTURE_2D, t);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_NEAREST);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_NEAREST);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
    glEGLImageTargetTexture2DOES(GL_TEXTURE_2D, img);
    return t;
}

static GLuint programa() {
    static const char* vs =
        "attribute vec2 p; varying vec2 uv;"
        "void main() { uv = p * 0.5 + 0.5; gl_Position = vec4(p, 0.0, 1.0); }";
    static const char* fs =
        "precision mediump float; varying vec2 uv; uniform sampler2D t;"
        "void main() { gl_FragColor = texture2D(t, uv); }";
    GLuint pr = glCreateProgram();
    for (int i = 0; i < 2; i++) {
        GLuint sh = glCreateShader(i ? GL_FRAGMENT_SHADER : GL_VERTEX_SHADER);
        glShaderSource(sh, 1, i ? &fs : &vs, nullptr);
        glCompileShader(sh);
        GLint ok = 0;
        glGetShaderiv(sh, GL_COMPILE_STATUS, &ok);
        if (!ok) return 0;
        glAttachShader(pr, sh);
    }
    glBindAttribLocation(pr, 0, "p");
    glLinkProgram(pr);
    GLint ok = 0;
    glGetProgramiv(pr, GL_LINK_STATUS, &ok);
    return ok ? pr : 0;
}

int main() {
    sp<GraphicBuffer> gb = new GraphicBuffer(
            N, N, android::PIXEL_FORMAT_RGBA_8888,
            GraphicBuffer::USAGE_HW_TEXTURE | GraphicBuffer::USAGE_SW_WRITE_NEVER |
                    GraphicBuffer::USAGE_SW_READ_NEVER,
            "lt02wifi_hwbitmap");
    if (gb->initCheck() != android::NO_ERROR) {
        fprintf(stderr, "ERRO GraphicBuffer: %d\n", gb->initCheck());
        return 2;
    }

    EGLDisplay d = eglGetDisplay(EGL_DEFAULT_DISPLAY);
    if (!eglInitialize(d, nullptr, nullptr)) return erro("eglInitialize");
    static const EGLint ac[] = {EGL_SURFACE_TYPE, EGL_PBUFFER_BIT, EGL_RENDERABLE_TYPE,
                                EGL_OPENGL_ES2_BIT, EGL_RED_SIZE, 8, EGL_GREEN_SIZE, 8,
                                EGL_BLUE_SIZE, 8, EGL_ALPHA_SIZE, 8, EGL_NONE};
    EGLConfig c;
    EGLint n = 0;
    if (!eglChooseConfig(d, ac, &c, 1, &n) || n < 1) return erro("eglChooseConfig");
    static const EGLint ia[] = {EGL_IMAGE_PRESERVED_KHR, EGL_TRUE, EGL_NONE};
    EGLClientBuffer cb = (EGLClientBuffer)gb->getNativeBuffer();

    // A: o uploader
    EGLSurface sa;
    EGLContext a = contexto(d, c, &sa);
    if (a == EGL_NO_CONTEXT) return erro("contexto A");
    static uint32_t px[N * N];
    for (int y = 0; y < N; y++)
        for (int x = 0; x < N; x++) px[y * N + x] = esperado(x, y);
    EGLImageKHR ima = eglCreateImageKHR(d, EGL_NO_CONTEXT, EGL_NATIVE_BUFFER_ANDROID, cb, ia);
    if (ima == EGL_NO_IMAGE_KHR) return erro("EGLImage A");
    GLuint ta = textura_da_imagem(ima);
    glPixelStorei(GL_UNPACK_ALIGNMENT, 1);
    glTexSubImage2D(GL_TEXTURE_2D, 0, 0, 0, N, N, GL_RGBA, GL_UNSIGNED_BYTE, px);
    EGLSyncKHR f = eglCreateSyncKHR(d, EGL_SYNC_FENCE_KHR, nullptr);
    if (f == EGL_NO_SYNC_KHR) return erro("fence A");
    glFlush();
    if (eglClientWaitSyncKHR(d, f, 0, 3000000000ull) != EGL_CONDITION_SATISFIED_KHR)
        return erro("espera da fence A");
    eglDestroySyncKHR(d, f);
    glDeleteTextures(1, &ta);
    eglDestroyImageKHR(d, ima);

    // B: o RenderThread
    EGLSurface sb;
    EGLContext b = contexto(d, c, &sb);
    if (b == EGL_NO_CONTEXT) return erro("contexto B");
    EGLImageKHR imb = eglCreateImageKHR(d, EGL_NO_CONTEXT, EGL_NATIVE_BUFFER_ANDROID, cb, ia);
    if (imb == EGL_NO_IMAGE_KHR) return erro("EGLImage B");
    GLuint pr = programa();
    if (!pr) return erro("programa");
    GLuint alvo, fbo;
    glGenTextures(1, &alvo);
    glBindTexture(GL_TEXTURE_2D, alvo);
    glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA, N, N, 0, GL_RGBA, GL_UNSIGNED_BYTE, nullptr);
    glGenFramebuffers(1, &fbo);
    glBindFramebuffer(GL_FRAMEBUFFER, fbo);
    glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, alvo, 0);
    if (glCheckFramebufferStatus(GL_FRAMEBUFFER) != GL_FRAMEBUFFER_COMPLETE) return erro("FBO B");
    GLuint tb = textura_da_imagem(imb);
    glViewport(0, 0, N, N);
    glClearColor(1, 0, 1, 1);  // magenta: o que nao foi desenhado
    glClear(GL_COLOR_BUFFER_BIT);
    glUseProgram(pr);
    glUniform1i(glGetUniformLocation(pr, "t"), 0);
    static const GLfloat quad[] = {-1, -1, 1, -1, -1, 1, 1, 1};
    glVertexAttribPointer(0, 2, GL_FLOAT, GL_FALSE, 0, quad);
    glEnableVertexAttribArray(0);
    glActiveTexture(GL_TEXTURE0);
    glBindTexture(GL_TEXTURE_2D, tb);
    glDrawArrays(GL_TRIANGLE_STRIP, 0, 4);
    static uint32_t lido[N * N];
    glReadPixels(0, 0, N, N, GL_RGBA, GL_UNSIGNED_BYTE, lido);
    if (glGetError() != GL_NO_ERROR) return erro("desenho B");

    int errados = 0, ex = -1, ey = -1;
    for (int y = 0; y < N; y++)
        for (int x = 0; x < N; x++)
            if (lido[y * N + x] != esperado(x, y) && errados++ == 0) ex = x, ey = y;
    eglMakeCurrent(d, EGL_NO_SURFACE, EGL_NO_SURFACE, EGL_NO_CONTEXT);
    eglDestroyImageKHR(d, imb);
    eglDestroyContext(d, a);
    eglDestroyContext(d, b);
    eglTerminate(d);
    if (errados) {
        printf("FALHA %d de %d pixels errados; o primeiro (%d,%d) = %08x, esperado %08x\n", errados,
               N * N, ex, ey, lido[ey * N + ex], esperado(ex, ey));
        return 1;
    }
    printf("ok    o bitmap subido no contexto A aparece no contexto B (%d pixels)\n", N * N);
    return 0;
}

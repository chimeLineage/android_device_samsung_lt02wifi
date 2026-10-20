/*
 * fbprobe: onde o quadro do SurfaceFlinger do 10 se perde no caminho do gralloc.mrvl ate o painel.
 *
 * O SF do 10 compoe num FBO preso a um EGLImage do buffer (GLESRenderEngine), nao mais num window
 * surface com eglSwapBuffers. No 17.1 #12 o screencap sai certo, mas a memoria do fb0 (0x17000000,
 * a que o painel le) segue com o splash do bootloader mesmo com o pan andando (20/10). Este teste
 * repete o caminho do SF com o SF parado e mede cada pedaco:
 *   1. buffer HW_FB (o wrapper do gralloc sobre o fb0): GPU pinta pelo FBO, glFinish, e o fb0 fisico
 *      (lido pelo /dev/graphics/fb0) tem que ter as cores;
 *   2. o mesmo buffer escrito pela CPU (lock) tem que aparecer no fb0 fisico;
 *   3. buffer normal da GPU: pinta pelo FBO e le pela CPU (o caminho do screencap);
 *   4. copia do buffer normal pra uma pagina do fb0 pela CPU, com o tempo, e pan pra ela: se o painel
 *      mostra metade verde e metade vermelha, o post por copia funciona.
 * Uso (root, com `stop` antes): fbprobe [segundos com o quadro do passo 4 na tela, padrao 0]
 * Sai 0 so se todos os passos passam; cada falha diz o valor lido e o esperado.
 * fbprobe comosf <args>: o mesmo, com o argv[0] do SurfaceFlinger (os blobs olham o cmdline).
 * fbprobe gatilho fb|normal[-sem-composer][-textura] [N]: qual chamada GL/EGL faz o quadro pintado
 * chegar ao alvo (o fb0 fisico pelo buffer HW_FB, ou a memoria de um buffer normal), com ou sem o
 * GRALLOC_USAGE_HW_COMPOSER que o FramebufferSurface pede e com ou sem GRALLOC_USAGE_HW_TEXTURE;
 * com N, so o fim do drawLayers do SF e o passo N da escada.
 *
 * O que ele mostrou (20/10): o libGLESv2_MRVL so grava na memoria do buffer o que foi desenhado num
 * FBO de EGLImage quando o EGLImage e destruido, e so com o cmdline do SF; com outro cmdline, so no
 * eglDestroyContext. glFinish, fence, glFlush, glReadPixels e amostrar a textura nao gravam. Por isso
 * os passos 1 e 3 so passam com `comosf`, e o conserto e o patch 0002 do frameworks/native (o alvo da
 * tela sem cache de EGLImage). O mapeamento de CPU do buffer da Vivante tem cache: uma linha lida ou
 * escrita fica velha, e o modo gatilho le uma linha nova a cada passo.
 */
#define EGL_EGLEXT_PROTOTYPES
#define GL_GLEXT_PROTOTYPES

#include <EGL/egl.h>
#include <EGL/eglext.h>
#include <GLES2/gl2.h>
#include <GLES2/gl2ext.h>
#include <fcntl.h>
#include <hardware/gralloc.h>
#include <linux/fb.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <time.h>
#include <ui/GraphicBuffer.h>
#include <unistd.h>

#include <functional>
#include <string>
#include <vector>

using android::GraphicBuffer;
using android::sp;

namespace {

constexpr uint32_t kRed = 0xff0000ffu;    // RGBA_8888 na memoria: r g b a
constexpr uint32_t kGreen = 0xff00ff00u;
constexpr uint32_t kBlue = 0xffff0000u;

int gFailures = 0;

void check(const char* what, uint32_t got, uint32_t want) {
    bool ok = got == want;
    printf("%s %-46s 0x%08x (esperado 0x%08x)\n", ok ? "ok   " : "FALHA", what, got, want);
    if (!ok) gFailures++;
}

double nowMs() {
    timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return ts.tv_sec * 1e3 + ts.tv_nsec / 1e6;
}

// Campos do private_handle_t do gralloc.mrvl (gc_gralloc_alloc, gc_gralloc_map): data[] comeca no
// byte 0xc do native_handle
int field(const native_handle_t* h, int byteOffset) {
    return h->data[(byteOffset - 0xc) / 4];
}

void dumpHandle(const char* name, const sp<GraphicBuffer>& gb) {
    const native_handle_t* h = gb->handle;
    printf("info  %s: numFds %d numInts %d flags 0x%x size %d offset 0x%x base 0x%08x gpu 0x%08x "
           "surface 0x%08x stride %u\n",
           name, h->numFds, h->numInts, field(h, 0x18), field(h, 0x1c), field(h, 0x20),
           field(h, 0x24), field(h, 0x2c), field(h, 0x4c), gb->getStride());
}

GLuint compile(GLenum type, const char* src) {
    GLuint s = glCreateShader(type);
    glShaderSource(s, 1, &src, nullptr);
    glCompileShader(s);
    GLint ok = 0;
    glGetShaderiv(s, GL_COMPILE_STATUS, &ok);
    if (!ok) {
        char log[512] = {};
        glGetShaderInfoLog(s, sizeof(log), nullptr, log);
        fprintf(stderr, "shader nao compila: %s\n", log);
        exit(2);
    }
    return s;
}

struct Gl {
    EGLDisplay dpy = EGL_NO_DISPLAY;
    EGLSurface pb = EGL_NO_SURFACE;
    EGLContext ctx = EGL_NO_CONTEXT;
    GLuint program = 0, texProgram = 0;
    GLint posLoc = -1, colorLoc = -1, texPosLoc = -1;

    void init() {
        dpy = eglGetDisplay(EGL_DEFAULT_DISPLAY);
        if (!eglInitialize(dpy, nullptr, nullptr)) {
            fprintf(stderr, "eglInitialize: 0x%x\n", eglGetError());
            exit(2);
        }
        const EGLint cfgAttrs[] = {EGL_RENDERABLE_TYPE, EGL_OPENGL_ES2_BIT, EGL_SURFACE_TYPE,
                                   EGL_PBUFFER_BIT, EGL_RED_SIZE, 8, EGL_GREEN_SIZE, 8,
                                   EGL_BLUE_SIZE, 8, EGL_ALPHA_SIZE, 8, EGL_NONE};
        EGLConfig cfg;
        EGLint n = 0;
        if (!eglChooseConfig(dpy, cfgAttrs, &cfg, 1, &n) || n < 1) {
            fprintf(stderr, "eglChooseConfig: 0x%x n=%d\n", eglGetError(), n);
            exit(2);
        }
        const EGLint pbAttrs[] = {EGL_WIDTH, 16, EGL_HEIGHT, 16, EGL_NONE};
        pb = eglCreatePbufferSurface(dpy, cfg, pbAttrs);
        const EGLint ctxAttrs[] = {EGL_CONTEXT_CLIENT_VERSION, 2, EGL_NONE};
        ctx = eglCreateContext(dpy, cfg, EGL_NO_CONTEXT, ctxAttrs);
        if (pb == EGL_NO_SURFACE || ctx == EGL_NO_CONTEXT || !eglMakeCurrent(dpy, pb, pb, ctx)) {
            fprintf(stderr, "contexto EGL: 0x%x\n", eglGetError());
            exit(2);
        }
        program = glCreateProgram();
        glAttachShader(program, compile(GL_VERTEX_SHADER,
                                        "attribute vec2 p;"
                                        "void main() { gl_Position = vec4(p, 0.0, 1.0); }"));
        glAttachShader(program, compile(GL_FRAGMENT_SHADER,
                                        "precision mediump float; uniform vec4 c;"
                                        "void main() { gl_FragColor = c; }"));
        glLinkProgram(program);
        posLoc = glGetAttribLocation(program, "p");
        colorLoc = glGetUniformLocation(program, "c");
        texProgram = glCreateProgram();
        glAttachShader(texProgram, compile(GL_VERTEX_SHADER,
                                           "attribute vec2 p; varying vec2 t;"
                                           "void main() { t = p * 0.5 + 0.5;"
                                           " gl_Position = vec4(p, 0.0, 1.0); }"));
        glAttachShader(texProgram, compile(GL_FRAGMENT_SHADER,
                                           "precision mediump float; uniform sampler2D s;"
                                           " varying vec2 t;"
                                           "void main() { gl_FragColor = texture2D(s, t); }"));
        glLinkProgram(texProgram);
        texPosLoc = glGetAttribLocation(texProgram, "p");
    }

    // Desenha amostrando `tex` no FBO que estiver preso: render-to-texture seguido de leitura
    void sample(GLuint tex) {
        const GLfloat quad[] = {-1, -1, 1, -1, -1, 1, 1, 1};
        glUseProgram(texProgram);
        glActiveTexture(GL_TEXTURE0);
        glBindTexture(GL_TEXTURE_2D, tex);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_NEAREST);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_NEAREST);
        glVertexAttribPointer(texPosLoc, 2, GL_FLOAT, GL_FALSE, 0, quad);
        glEnableVertexAttribArray(texPosLoc);
        glDrawArrays(GL_TRIANGLE_STRIP, 0, 4);
    }

    EGLImageKHR image(const sp<GraphicBuffer>& gb) {
        const EGLint imgAttrs[] = {EGL_IMAGE_PRESERVED_KHR, EGL_TRUE, EGL_NONE};
        EGLImageKHR img = eglCreateImageKHR(dpy, EGL_NO_CONTEXT, EGL_NATIVE_BUFFER_ANDROID,
                                            (EGLClientBuffer)gb->getNativeBuffer(), imgAttrs);
        if (img == EGL_NO_IMAGE_KHR) {
            fprintf(stderr, "eglCreateImageKHR: 0x%x\n", eglGetError());
            exit(2);
        }
        return img;
    }

    // Como o GLESRenderEngine::bindFrameBuffer do 10: textura do EGLImage presa ao FBO
    void bind(GLuint fbo, GLuint tex, EGLImageKHR img) {
        glBindTexture(GL_TEXTURE_2D, tex);
        glEGLImageTargetTexture2DOES(GL_TEXTURE_2D, img);
        glBindFramebuffer(GL_FRAMEBUFFER, fbo);
        glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, tex, 0);
        GLenum status = glCheckFramebufferStatus(GL_FRAMEBUFFER);
        if (status != GL_FRAMEBUFFER_COMPLETE) {
            fprintf(stderr, "FBO incompleto: 0x%x\n", status);
            exit(2);
        }
    }

    // Fundo `right` por glClear e a metade esquerda `left` por um quad desenhado
    void draw(uint32_t width, uint32_t height, uint32_t left, uint32_t right) {
        auto c = [](uint32_t v, int shift) { return ((v >> shift) & 0xff) / 255.0f; };
        glViewport(0, 0, width, height);
        glClearColor(c(right, 0), c(right, 8), c(right, 16), 1);
        glClear(GL_COLOR_BUFFER_BIT);
        const GLfloat quad[] = {-1, -1, 0, -1, -1, 1, 0, 1};
        glUseProgram(program);
        glUniform4f(colorLoc, c(left, 0), c(left, 8), c(left, 16), 1);
        glVertexAttribPointer(posLoc, 2, GL_FLOAT, GL_FALSE, 0, quad);
        glEnableVertexAttribArray(posLoc);
        glDrawArrays(GL_TRIANGLE_STRIP, 0, 4);
    }

    // O finish() do GLESRenderEngine do 10 (sem EGL_ANDROID_native_fence_sync): fence + espera
    void sfFinish() {
        EGLSyncKHR sync = eglCreateSyncKHR(dpy, EGL_SYNC_FENCE_KHR, nullptr);
        if (sync == EGL_NO_SYNC_KHR) {
            fprintf(stderr, "eglCreateSyncKHR: 0x%x\n", eglGetError());
            exit(2);
        }
        eglClientWaitSyncKHR(dpy, sync, EGL_SYNC_FLUSH_COMMANDS_BIT_KHR, 2000000000);
        eglDestroySyncKHR(dpy, sync);
    }

    // Passos 1 e 3: pinta, glFinish e desmonta tudo
    bool paint(const sp<GraphicBuffer>& gb) {
        EGLImageKHR img = image(gb);
        GLuint tex, fbo;
        glGenTextures(1, &tex);
        glGenFramebuffers(1, &fbo);
        bind(fbo, tex, img);
        draw(gb->getWidth(), gb->getHeight(), kGreen, kRed);
        glFinish();
        GLenum err = glGetError();
        if (err != GL_NO_ERROR) {
            printf("FALHA glGetError 0x%x\n", err);
            gFailures++;
        }
        glBindFramebuffer(GL_FRAMEBUFFER, 0);
        glDeleteFramebuffers(1, &fbo);
        glDeleteTextures(1, &tex);
        eglDestroyImageKHR(dpy, img);
        return true;
    }
};

struct Fb {
    int fd = -1;
    fb_var_screeninfo var{};
    fb_fix_screeninfo fix{};
    uint8_t* map = nullptr;

    void open() {
        fd = ::open("/dev/graphics/fb0", O_RDWR);
        if (fd < 0 || ioctl(fd, FBIOGET_VSCREENINFO, &var) || ioctl(fd, FBIOGET_FSCREENINFO, &fix)) {
            perror("fb0");
            exit(2);
        }
        map = static_cast<uint8_t*>(
                mmap(nullptr, fix.smem_len, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0));
        if (map == MAP_FAILED) {
            perror("mmap fb0");
            exit(2);
        }
        printf("info  fb0: %ux%u virtual %ux%u line %u smem 0x%08lx+0x%x yoffset %u\n", var.xres,
               var.yres, var.xres_virtual, var.yres_virtual, fix.line_length, fix.smem_start,
               fix.smem_len, var.yoffset);
    }

    // A memoria fisica pelo read() do driver, sem passar pelo mmap deste processo
    uint32_t physPixel(uint32_t byteOffset, uint32_t x, uint32_t y) {
        uint32_t px = 0;
        if (pread(fd, &px, sizeof(px), byteOffset + y * fix.line_length + x * 4) != sizeof(px)) {
            perror("pread fb0");
            exit(2);
        }
        return px;
    }

    void pan(uint32_t page) {
        var.yoffset = page * var.yres;
        if (ioctl(fd, FBIOPAN_DISPLAY, &var)) perror("FBIOPAN_DISPLAY");
    }
};

uint32_t pixelAt(const void* base, uint32_t stride, uint32_t x, uint32_t y) {
    return static_cast<const uint32_t*>(base)[y * stride + x];
}

// Modo gatilho: o alvo pintado como o SF do 10 pinta (EGLImage guardado, um FBO so, finish por
// fence, unbind) e depois uma escada de chamadas; diz depois de qual o quadro chega. Alvo "fb": o
// buffer HW_FB, lido no fb0 fisico. Alvo "normal": o buffer do FramebufferSurface sem HW_FB, lido
// pelo lock da CPU (que no gralloc.mrvl espera o sinal do resolve). Sai 0 se ja chega com a
// sequencia do SF.
int triggerMode(Fb& fb, Gl& gl, bool normal, bool composer, bool texture, int only) {
    const uint32_t w = fb.var.xres, h = fb.var.yres;
    const uint32_t xLeft = w / 4, xRight = 3 * w / 4;
    const uint64_t usage = GRALLOC_USAGE_HW_RENDER |
                           (normal ? GRALLOC_USAGE_SW_READ_OFTEN : GRALLOC_USAGE_HW_FB) |
                           (composer ? GRALLOC_USAGE_HW_COMPOSER : 0) |
                           (texture ? GRALLOC_USAGE_HW_TEXTURE : 0);
    printf("info  uso do alvo: 0x%llx\n", static_cast<unsigned long long>(usage));
    sp<GraphicBuffer> fbBuf =
            new GraphicBuffer(w, h, HAL_PIXEL_FORMAT_RGBA_8888, 1, usage, "fbprobe-target");
    sp<GraphicBuffer> other = new GraphicBuffer(
            w, h, HAL_PIXEL_FORMAT_RGBA_8888, 1, GRALLOC_USAGE_HW_RENDER | GRALLOC_USAGE_HW_TEXTURE,
            "fbprobe-other");
    if (fbBuf->initCheck() != android::NO_ERROR || other->initCheck() != android::NO_ERROR) {
        printf("FALHA alocar os buffers\n");
        return 2;
    }
    dumpHandle(normal ? "normal" : "HW_FB ", fbBuf);
    const uint32_t slot = field(fbBuf->handle, 0x20);
    // O mapeamento de CPU do buffer da Vivante tem cache e ninguem invalida depois da GPU: uma
    // linha lida (ou escrita) uma vez fica velha. Sem limpar pela CPU, cada passo le uma linha que a
    // CPU nunca tocou, e as cores mudam a cada execucao pra nao bater com o que sobrou na memoria.
    srand(time(nullptr) ^ getpid());
    const uint32_t left = kGreen | (rand() % 200 + 30), right = kRed | (rand() % 200 + 30) << 8;
    printf("info  cores desta volta: 0x%08x 0x%08x\n", left, right);
    auto read = [&](uint32_t x, uint32_t y) {
        if (!normal) return fb.physPixel(slot, x, y);
        void* p = nullptr;
        if (fbBuf->lock(GRALLOC_USAGE_SW_READ_OFTEN, &p) != 0) {
            fprintf(stderr, "lock do alvo\n");
            exit(2);
        }
        uint32_t px = pixelAt(p, fbBuf->getStride(), x, y);
        fbBuf->unlock();
        return px;
    };

    EGLImageKHR img = gl.image(fbBuf), imgOther = gl.image(other);
    GLuint tex, fbo;
    glGenTextures(1, &tex);
    glGenFramebuffers(1, &fbo);
    gl.bind(fbo, tex, img);
    gl.draw(w, h, left, right);

    struct Step {
        const char* name;
        std::function<void()> run;
    };
    const Step steps[] = {
            {"o fim do drawLayers do SF (fence + unbind)",
             [&] {
                 gl.sfFinish();
                 glBindFramebuffer(GL_FRAMEBUFFER, 0);
             }},
            {"100 ms de espera", [] { usleep(100 * 1000); }},
            {"glFlush", [] { glFlush(); }},
            {"glFinish", [] { glFinish(); }},
            {"o quadro seguinte do SF em outro buffer",
             [&] {
                 gl.bind(fbo, tex, imgOther);
                 gl.draw(w, h, kBlue, kBlue);
                 gl.sfFinish();
                 glBindFramebuffer(GL_FRAMEBUFFER, 0);
             }},
            {"glFinish depois do quadro seguinte", [] { glFinish(); }},
            {"eglSwapBuffers do pbuffer", [&] { eglSwapBuffers(gl.dpy, gl.pb); }},
            {"eglWaitClient e eglWaitNative", [] {
                 eglWaitClient();
                 eglWaitNative(EGL_CORE_NATIVE_ENGINE);
             }},
            {"glReadPixels do FBO do alvo",
             [&] {
                 gl.bind(fbo, tex, img);
                 uint32_t px;
                 glReadPixels(0, 0, 1, 1, GL_RGBA, GL_UNSIGNED_BYTE, &px);
                 glBindFramebuffer(GL_FRAMEBUFFER, 0);
             }},
            {"amostrar a textura do alvo noutro FBO + fence",
             [&] {
                 GLuint scratchTex, scratchFbo;
                 glGenTextures(1, &scratchTex);
                 glGenFramebuffers(1, &scratchFbo);
                 EGLImageKHR scratch = gl.image(other);
                 GLuint targetTex;
                 glGenTextures(1, &targetTex);
                 glBindTexture(GL_TEXTURE_2D, targetTex);
                 glEGLImageTargetTexture2DOES(GL_TEXTURE_2D, img);
                 gl.bind(scratchFbo, scratchTex, scratch);
                 gl.sample(targetTex);
                 gl.sfFinish();
                 glBindFramebuffer(GL_FRAMEBUFFER, 0);
                 glDeleteFramebuffers(1, &scratchFbo);
                 glDeleteTextures(1, &scratchTex);
                 glDeleteTextures(1, &targetTex);
                 eglDestroyImageKHR(gl.dpy, scratch);
             }},
            {"eglReleaseThread e eglMakeCurrent de volta", [&] {
                 eglReleaseThread();
                 eglMakeCurrent(gl.dpy, gl.pb, gl.pb, gl.ctx);
             }},
            {"eglDestroyImageKHR do alvo", [&] { eglDestroyImageKHR(gl.dpy, img); }},
            {"eglMakeCurrent sem contexto e de volta",
             [&] {
                 eglMakeCurrent(gl.dpy, EGL_NO_SURFACE, EGL_NO_SURFACE, EGL_NO_CONTEXT);
                 eglMakeCurrent(gl.dpy, gl.pb, gl.pb, gl.ctx);
             }},
            {"glDeleteFramebuffers", [&] { glDeleteFramebuffers(1, &fbo); }},
            {"glDeleteTextures", [&] { glDeleteTextures(1, &tex); }},
            {"eglDestroyContext", [&] {
                 eglMakeCurrent(gl.dpy, EGL_NO_SURFACE, EGL_NO_SURFACE, EGL_NO_CONTEXT);
                 eglDestroyContext(gl.dpy, gl.ctx);
             }},
            {"eglTerminate", [&] { eglTerminate(gl.dpy); }},
    };
    const int count = sizeof(steps) / sizeof(steps[0]);
    // So o fim do drawLayers e o passo pedido, pra confirmar um gatilho sem os anteriores
    std::vector<int> order;
    if (only > 0 && only < count) {
        order = {0, only};
    } else {
        for (int i = 0; i < count; i++) order.push_back(i);
    }
    int first = -1;
    for (int i : order) {
        steps[i].run();
        const uint32_t y = 20 + 37 * i;
        uint32_t l = read(xLeft, y), r = read(xRight, y);
        bool there = l == left && r == right;
        printf("%s depois de %-44s 0x%08x 0x%08x\n", there ? "chega" : "nada ", steps[i].name, l, r);
        if (there && first < 0) first = i;
    }
    if (first < 0) {
        printf("o quadro nao chegou em nenhum passo\n");
        return 1;
    }
    printf("primeiro passo que leva o quadro ao alvo: %s\n", steps[first].name);
    return first == 0 ? 0 : 1;
}

}  // namespace

int main(int argc, char** argv) {
    // Sem buffer: um SIGBUS no meio da escada nao pode levar junto as linhas ja impressas
    setvbuf(stdout, nullptr, _IONBF, 0);
    // O libEGL_MRVL e o libGLESv2_MRVL mudam de comportamento quando o /proc/self/cmdline e o do
    // SurfaceFlinger: "comosf" reexecuta este binario com esse argv[0]
    if (argc > 1 && strcmp(argv[1], "comosf") == 0) {
        std::vector<char*> args = {const_cast<char*>("/system/bin/surfaceflinger")};
        for (int i = 2; i < argc; i++) args.push_back(argv[i]);
        args.push_back(nullptr);
        execv("/proc/self/exe", args.data());
        perror("execv");
        return 2;
    }
    char cmdline[64] = {};
    FILE* self = fopen("/proc/self/cmdline", "r");
    if (self) {
        fread(cmdline, 1, sizeof(cmdline) - 1, self);
        fclose(self);
    }
    printf("info  cmdline: %s\n", cmdline);
    Fb fb;
    fb.open();
    Gl gl;
    gl.init();
    if (argc > 2 && strcmp(argv[1], "gatilho") == 0) {
        // alvo: fb ou normal, seguido de -sem-composer e/ou -textura, nessa ordem
        const std::string target = argv[2];
        const bool normal = target.rfind("normal", 0) == 0;
        std::string rest = target.substr(normal ? 6 : 2);
        const bool composer = rest.rfind("-sem-composer", 0) != 0;
        if (!composer) rest = rest.substr(13);
        const bool texture = rest == "-textura";
        if ((!normal && target.rfind("fb", 0) != 0) || !(rest.empty() || texture)) {
            fprintf(stderr, "alvo desconhecido '%s': fb ou normal, com -sem-composer e/ou "
                            "-textura depois\n", argv[2]);
            return 2;
        }
        return triggerMode(fb, gl, normal, composer, texture, argc > 3 ? atoi(argv[3]) : -1);
    }
    int holdSeconds = argc > 1 ? atoi(argv[1]) : 0;
    const uint32_t w = fb.var.xres, h = fb.var.yres;
    const uint32_t yMid = h / 2, xLeft = w / 4, xRight = 3 * w / 4;

    // 1 e 2: buffer de framebuffer, com o uso do FramebufferSurface do SF
    sp<GraphicBuffer> fbBuf = new GraphicBuffer(
            w, h, HAL_PIXEL_FORMAT_RGBA_8888, 1,
            GRALLOC_USAGE_HW_FB | GRALLOC_USAGE_HW_RENDER | GRALLOC_USAGE_HW_COMPOSER, "fbprobe-fb");
    if (fbBuf->initCheck() != android::NO_ERROR) {
        printf("FALHA alocar buffer HW_FB: %d\n", fbBuf->initCheck());
        return 1;
    }
    dumpHandle("HW_FB ", fbBuf);
    const uint32_t slot = field(fbBuf->handle, 0x20);
    if (gl.paint(fbBuf)) {
        check("1 HW_FB pela GPU: fb0 fisico, metade esquerda", fb.physPixel(slot, xLeft, yMid),
              kGreen);
        check("1 HW_FB pela GPU: fb0 fisico, metade direita", fb.physPixel(slot, xRight, yMid),
              kRed);
    }
    void* vaddr = nullptr;
    if (fbBuf->lock(GRALLOC_USAGE_SW_WRITE_OFTEN | GRALLOC_USAGE_SW_READ_OFTEN, &vaddr) == 0) {
        uint32_t* row = static_cast<uint32_t*>(vaddr) + 5 * fbBuf->getStride();
        for (uint32_t x = 0; x < w; x++) row[x] = kBlue;
        fbBuf->unlock();
        check("2 HW_FB pela CPU: fb0 fisico, linha 5", fb.physPixel(slot, xLeft, 5), kBlue);
    } else {
        printf("FALHA lock do buffer HW_FB\n");
        gFailures++;
    }

    // 3: buffer normal, o caminho do screencap
    sp<GraphicBuffer> buf = new GraphicBuffer(
            w, h, HAL_PIXEL_FORMAT_RGBA_8888, 1,
            GRALLOC_USAGE_HW_RENDER | GRALLOC_USAGE_HW_TEXTURE | GRALLOC_USAGE_SW_READ_OFTEN,
            "fbprobe-normal");
    if (buf->initCheck() != android::NO_ERROR) {
        printf("FALHA alocar buffer normal: %d\n", buf->initCheck());
        return 1;
    }
    dumpHandle("normal", buf);
    if (!gl.paint(buf)) return 1;
    if (buf->lock(GRALLOC_USAGE_SW_READ_OFTEN, &vaddr) != 0) {
        printf("FALHA lock do buffer normal\n");
        return 1;
    }
    const uint32_t stride = buf->getStride();
    check("3 normal pela GPU: lido pela CPU, esquerda", pixelAt(vaddr, stride, xLeft, yMid), kGreen);
    check("3 normal pela GPU: lido pela CPU, direita", pixelAt(vaddr, stride, xRight, yMid), kRed);

    // 4: copia pela CPU pra pagina que nao esta na tela, e pan
    const uint32_t page = (fb.var.yoffset / h + 1) % (fb.var.yres_virtual / h);
    const size_t rowBytes = w * 4;
    std::vector<uint8_t> cached(rowBytes * h, 0x80);
    double t0 = nowMs();
    const int kRounds = 10;
    for (int i = 0; i < kRounds; i++) {
        for (uint32_t y = 0; y < h; y++) {
            memcpy(fb.map + (page * h + y) * fb.fix.line_length,
                   static_cast<uint8_t*>(vaddr) + y * stride * 4, rowBytes);
        }
    }
    double copyMs = (nowMs() - t0) / kRounds;
    t0 = nowMs();
    for (int i = 0; i < kRounds; i++) {
        for (uint32_t y = 0; y < h; y++) {
            memcpy(cached.data() + y * rowBytes, static_cast<uint8_t*>(vaddr) + y * stride * 4,
                   rowBytes);
        }
    }
    double readMs = (nowMs() - t0) / kRounds;
    t0 = nowMs();
    for (int i = 0; i < kRounds; i++) {
        for (uint32_t y = 0; y < h; y++) {
            memcpy(fb.map + (page * h + y) * fb.fix.line_length, cached.data() + y * rowBytes,
                   rowBytes);
        }
    }
    double writeMs = (nowMs() - t0) / kRounds;
    // A ultima volta deixa o quadro da GPU na pagina
    for (uint32_t y = 0; y < h; y++) {
        memcpy(fb.map + (page * h + y) * fb.fix.line_length,
               static_cast<uint8_t*>(vaddr) + y * stride * 4, rowBytes);
    }
    buf->unlock();
    const uint32_t pageOffset = page * h * fb.fix.line_length;
    check("4 copia CPU -> fb0 fisico, esquerda", fb.physPixel(pageOffset, xLeft, yMid), kGreen);
    check("4 copia CPU -> fb0 fisico, direita", fb.physPixel(pageOffset, xRight, yMid), kRed);
    printf("info  quadro %ux%u: buffer->fb0 %.2f ms, buffer->RAM %.2f ms, RAM->fb0 %.2f ms\n", w, h,
           copyMs, readMs, writeMs);
    fb.pan(page);
    printf("info  pan pra pagina %u: o painel deve mostrar verde a esquerda, vermelho a direita\n",
           page);
    if (holdSeconds > 0) sleep(holdSeconds);

    printf(gFailures ? "FALHOU (%d)\n" : "PASSOU\n", gFailures);
    return gFailures ? 1 : 0;
}

/* sunstone GLES2 smoke test — GBM rendernode + EGL surfaceless + FBO readback.
 * Proves the panfrost userspace stack end-to-end: context creation on
 * /dev/dri/renderD128 and a verified render result (glReadPixels).
 */
#include <stdio.h>
#include <fcntl.h>
#include <unistd.h>
#include <gbm.h>
#include <EGL/egl.h>
#include <EGL/eglext.h>
#include <GLES2/gl2.h>

int main(void)
{
	int fd = open("/dev/dri/renderD128", O_RDWR);
	if (fd < 0) { perror("open renderD128"); return 1; }

	struct gbm_device *gbm = gbm_create_device(fd);
	if (!gbm) { fprintf(stderr, "gbm_create_device failed\n"); return 1; }

	PFNEGLGETPLATFORMDISPLAYEXTPROC getplat =
		(void *)eglGetProcAddress("eglGetPlatformDisplayEXT");
	EGLDisplay dpy = getplat(EGL_PLATFORM_GBM_KHR, gbm, NULL);
	if (dpy == EGL_NO_DISPLAY) { fprintf(stderr, "no EGL display\n"); return 1; }

	EGLint maj, min;
	if (!eglInitialize(dpy, &maj, &min)) {
		fprintf(stderr, "eglInitialize err=0x%x\n", eglGetError());
		return 1;
	}
	printf("EGL %d.%d vendor=%s\n", maj, min, eglQueryString(dpy, EGL_VENDOR));
	eglBindAPI(EGL_OPENGL_ES_API);

	EGLint cfg_attr[] = {
		EGL_RENDERABLE_TYPE, EGL_OPENGL_ES2_BIT,
		EGL_NONE
	};
	EGLConfig cfg; EGLint n;
	if (!eglChooseConfig(dpy, cfg_attr, &cfg, 1, &n) || n < 1) {
		fprintf(stderr, "eglChooseConfig err=0x%x n=%d\n", eglGetError(), n);
		return 1;
	}

	EGLint ctx_attr[] = { EGL_CONTEXT_CLIENT_VERSION, 2, EGL_NONE };
	EGLContext ctx = eglCreateContext(dpy, cfg, EGL_NO_CONTEXT, ctx_attr);
	if (ctx == EGL_NO_CONTEXT) {
		fprintf(stderr, "eglCreateContext err=0x%x\n", eglGetError());
		return 1;
	}
	if (!eglMakeCurrent(dpy, EGL_NO_SURFACE, EGL_NO_SURFACE, ctx)) {
		fprintf(stderr, "eglMakeCurrent(surfaceless) err=0x%x\n", eglGetError());
		return 1;
	}

	printf("GL_RENDERER=%s\n", glGetString(GL_RENDERER));
	printf("GL_VERSION=%s\n", glGetString(GL_VERSION));

	GLuint fbo, tex;
	glGenFramebuffers(1, &fbo);
	glBindFramebuffer(GL_FRAMEBUFFER, fbo);
	glGenTextures(1, &tex);
	glBindTexture(GL_TEXTURE_2D, tex);
	glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA, 64, 64, 0, GL_RGBA, GL_UNSIGNED_BYTE, NULL);
	glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, tex, 0);
	if (glCheckFramebufferStatus(GL_FRAMEBUFFER) != GL_FRAMEBUFFER_COMPLETE) {
		fprintf(stderr, "FBO incomplete\n");
		return 1;
	}

	glViewport(0, 0, 64, 64);
	glClearColor(0.25f, 0.5f, 0.75f, 1.0f);
	glClear(GL_COLOR_BUFFER_BIT);
	glFinish();

	unsigned char px[4] = { 0, 0, 0, 0 };
	glReadPixels(0, 0, 1, 1, GL_RGBA, GL_UNSIGNED_BYTE, px);
	printf("READBACK %d %d %d %d (expect ~64 ~128 ~192 255)\n",
	       px[0], px[1], px[2], px[3]);

	int ok = (px[0] >= 58 && px[0] <= 70) &&
		 (px[1] >= 120 && px[1] <= 136) &&
		 (px[2] >= 184 && px[2] <= 200) &&
		 (px[3] == 255);
	printf(ok ? "GLES2_SMOKE: PASS\n" : "GLES2_SMOKE: FAIL\n");
	return ok ? 0 : 2;
}

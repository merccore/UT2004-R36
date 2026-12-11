#include "OpenGLDrv.h"
#include <squish.h>
#include <stdlib.h>
#include <string.h>

FOpenGLResource::FOpenGLResource(UOpenGLRenderDevice* InRenDev,QWORD InCacheId)
:	RenDev(InRenDev), CacheId(InCacheId), CachedRevision(0)
{
	RenDev->Resources.Set(CacheId,this);
}

FOpenGLResource::~FOpenGLResource()
{
	RenDev->Resources.Remove(CacheId);
}

FOpenGLTexture::FOpenGLTexture(UOpenGLRenderDevice* InRenDev,QWORD InCacheId)
:	FOpenGLResource(InRenDev,InCacheId), Texture(0), Target(GL_TEXTURE_2D), InternalFormat(0)
,	Width(0), Height(0), NumMips(0), Framebuffer(0), DepthStencil(0)
{}

FOpenGLTexture::~FOpenGLTexture()
{
	Release();
}

// Engine textures are BGRA in memory, ES has no BGRA format and texture swizzles are not used.
static void SwapRedBlue(BYTE* Data,INT NumPixels)
{
	for( INT i=0; i<NumPixels; i++, Data+=4 )
		Exchange(Data[0],Data[2]);
}

static void BindForUpload(UOpenGLRenderDevice* RenDev,GLenum Target,GLuint Texture)
{
	glActiveTexture(GL_TEXTURE0);
	glBindTexture(Target,Texture);
	RenDev->GL.Textures[0]			= Texture;
	RenDev->GL.TextureTargets[0]	= Target;
}

void FOpenGLTexture::Release()
{
	if( Texture )
	{
		for( INT i=0; i<OGL_MAX_TEXTURES; i++ )
			if( RenDev->GL.Textures[i] == Texture )
				RenDev->GL.Textures[i] = 0;
		glDeleteTextures(1,&Texture);
	}
	if( Framebuffer )
	{
		if( RenDev->GL.Framebuffer == Framebuffer )
			RenDev->GL.Framebuffer = (GLuint)-1;
		glDeleteFramebuffers(1,&Framebuffer);
	}
	if( DepthStencil )
		glDeleteRenderbuffers(1,&DepthStencil);
	Texture = Framebuffer = DepthStencil = 0;
}

// Immutable storage, so a changed size or format needs a new texture.
void FOpenGLTexture::Allocate(GLenum InTarget,GLenum InFormat,INT InWidth,INT InHeight,INT InNumMips)
{
	Release();
	Target			= InTarget;
	InternalFormat	= InFormat;
	Width			= InWidth;
	Height			= InHeight;
	NumMips			= InNumMips;
	glGenTextures(1,&Texture);
	BindForUpload(RenDev,Target,Texture);
	glTexStorage2D(Target,NumMips,InternalFormat,Width,Height);
}

// ---------------------------------------------------------------------------
// R36H: ETC2 transcoding for DXT textures when the GPU has no DXT (Mali-G31).
// Emits only the ETC1 subset of ETC2: individual (444) or differential
// (555+3-bit delta, always in range) base colors, two flip partitions and
// the eight intensity tables. Differential overflow would be decoded as
// T/H/planar modes by ETC2 hardware, so those candidates are rejected.
// Scan order is the ETC vertical scan (index = x*4+y); selector bits are
// packed exactly as in the Khronos/OpenGL ES ETC2 block layout.
// ---------------------------------------------------------------------------
#ifndef GL_COMPRESSED_RGB8_ETC2
#define GL_COMPRESSED_RGB8_ETC2 0x9274
#endif

static INT R36HETC2Clamp(INT V, INT Lo, INT Hi) { return V < Lo ? Lo : (V > Hi ? Hi : V); }
static INT R36HETC2Expand4(INT V) { return (V << 4) | V; }
static INT R36HETC2Expand5(INT V) { return (V << 3) | (V >> 2); }
static INT R36HETC2Quantize(INT V8, INT Bits) { INT Max = (1 << Bits) - 1; return (V8 * Max + 127) / 255; }

// Encodes one 4x4 block. Src points to RGBA pixels with row stride Stride
// bytes; Out receives the 8-byte compressed block.
static void R36HEncodeETC2Block(const BYTE* Src, INT Stride, BYTE* Out)
{
	static const INT Delta[8][2] = { { 2, 8 }, { 5, 17 }, { 9, 29 }, { 13, 42 }, { 18, 60 }, { 24, 80 }, { 33, 106 }, { 47, 183 } };
	INT Px[16][3];
	for( INT X = 0; X < 4; X++ )
		for( INT Y = 0; Y < 4; Y++ )
		{
			INT Idx = X * 4 + Y;
			const BYTE* P = Src + Y * Stride + X * 4;
			Px[Idx][0] = P[0]; Px[Idx][1] = P[1]; Px[Idx][2] = P[2];
		}
	INT BestError = 0x7fffffff, BestFlip = 0, BestDiff = 0, BestCW1 = 0, BestCW2 = 0;
	INT BestQ1[3] = { 0, 0, 0 }, BestQ2[3] = { 0, 0, 0 };
	INT BestSel[16] = { 0 };
	// Fast path: try the lower-variance partition first; try the other
	// partition only when the fit is poor (MSE per channel > 200). This keeps
	// quality on edge blocks while roughly halving encode time on smooth ones
	// (matters on the in-order Cortex-A35 of the RK3326).
	INT FlipOrder[2] = { 0, 1 };
	{
		INT SS[2] = { 0, 0 };
		for( INT F = 0; F < 2; F++ )
		{
			INT GA[2][3] = { { 0, 0, 0 }, { 0, 0, 0 } };
			for( INT Idx = 0; Idx < 16; Idx++ )
			{
				INT X = Idx / 4, Y = Idx % 4;
				INT Second = F == 0 ? (X >= 2) : (Y >= 2);
				for( INT C = 0; C < 3; C++ ) GA[Second][C] += Px[Idx][C];
			}
			for( INT Idx = 0; Idx < 16; Idx++ )
			{
				INT X = Idx / 4, Y = Idx % 4;
				INT Second = F == 0 ? (X >= 2) : (Y >= 2);
				for( INT C = 0; C < 3; C++ ) { INT D = Px[Idx][C] - GA[Second][C] / 8; SS[F] += D * D; }
			}
		}
		if( SS[1] < SS[0] ) { FlipOrder[0] = 1; FlipOrder[1] = 0; }
	}
	for( INT FlipIdx = 0; FlipIdx < 2; FlipIdx++ )
	{
		INT Flip = FlipOrder[FlipIdx];
		INT Groups[2][8];
		INT Count[2] = { 0, 0 };
		for( INT Idx = 0; Idx < 16; Idx++ )
		{
			INT X = Idx / 4, Y = Idx % 4;
			INT Second = Flip == 0 ? (X >= 2) : (Y >= 2);
			Groups[Second][Count[Second]++] = Idx;
		}
		INT Avg[2][3];
		for( INT G = 0; G < 2; G++ )
		{
			for( INT C = 0; C < 3; C++ ) Avg[G][C] = 0;
			for( INT i = 0; i < 8; i++ )
				for( INT C = 0; C < 3; C++ ) Avg[G][C] += Px[Groups[G][i]][C];
			for( INT C = 0; C < 3; C++ ) Avg[G][C] /= 8;
		}
		for( INT Diff = 0; Diff < 2; Diff++ )
		{
			INT Q1[3], Q2[3], Bases[2][3];
			if( Diff == 0 )
			{
				for( INT C = 0; C < 3; C++ )
				{
					Q1[C] = R36HETC2Quantize(Avg[0][C], 4);
					Q2[C] = R36HETC2Quantize(Avg[1][C], 4);
					Bases[0][C] = R36HETC2Expand4(Q1[C]);
					Bases[1][C] = R36HETC2Expand4(Q2[C]);
				}
			}
			else
			{
				UBOOL Ok = 1;
				for( INT C = 0; C < 3; C++ )
				{
					Q1[C] = R36HETC2Quantize(Avg[0][C], 5);
					INT DeltaQ = R36HETC2Clamp(R36HETC2Quantize(Avg[1][C], 5) - Q1[C], -4, 3);
					Q2[C] = Q1[C] + DeltaQ;
					if( Q2[C] < 0 || Q2[C] > 31 ) Ok = 0;
					Bases[0][C] = R36HETC2Expand5(Q1[C]);
					Bases[1][C] = R36HETC2Expand5(Q2[C]);
				}
				if( !Ok ) continue; // would trigger ETC2 T/H/planar modes; individual mode is used instead
			}
			INT Total = 0, CWs[2] = { 0, 0 }, Sel[16] = { 0 };
			for( INT G = 0; G < 2; G++ )
			{
				INT BestCW = 0, BestErr = 0x7fffffff, BestGSel[8] = { 0 };
				for( INT CW = 0; CW < 8; CW++ )
				{
					INT D[4] = { Delta[CW][0], Delta[CW][1], -Delta[CW][0], -Delta[CW][1] };
					INT Err = 0, GSel[8] = { 0 };
					for( INT i = 0; i < 8; i++ )
					{
						INT Idx = Groups[G][i], BS = 0, BE = 0x7fffffff;
						for( INT S = 0; S < 4; S++ )
						{
							INT E = 0;
							for( INT C = 0; C < 3; C++ )
							{
								INT Dec = R36HETC2Clamp(Bases[G][C] + D[S], 0, 255);
								INT Diffv = Dec - Px[Idx][C];
								E += Diffv * Diffv;
							}
							if( E < BE ) { BE = E; BS = S; }
						}
						Err += BE; GSel[i] = BS;
						if( Err >= BestErr ) break; // cannot win; same choice as a full search
					}
					if( Err < BestErr ) { BestErr = Err; BestCW = CW; appMemcpy(BestGSel, GSel, sizeof(GSel)); }
				}
				Total += BestErr; CWs[G] = BestCW;
				for( INT i = 0; i < 8; i++ ) Sel[Groups[G][i]] = BestGSel[i];
			}
			if( Total < BestError )
			{
				BestError = Total; BestFlip = Flip; BestDiff = Diff; BestCW1 = CWs[0]; BestCW2 = CWs[1];
				appMemcpy(BestQ1, Q1, sizeof(Q1)); appMemcpy(BestQ2, Q2, sizeof(Q2)); appMemcpy(BestSel, Sel, sizeof(Sel));
			}
		}
		if( FlipIdx == 0 && BestError <= 16 * 3 * 200 ) break; // good enough fit; skip other partition
	}
	appMemzero(Out, 8);
	if( BestDiff == 0 )
	{
		Out[0] = (BYTE)((BestQ2[0] & 15) | ((BestQ1[0] & 15) << 4));
		Out[1] = (BYTE)((BestQ2[1] & 15) | ((BestQ1[1] & 15) << 4));
		Out[2] = (BYTE)((BestQ2[2] & 15) | ((BestQ1[2] & 15) << 4));
	}
	else
	{
		for( INT C = 0; C < 3; C++ )
			Out[C] = (BYTE)(((BestQ2[C] - BestQ1[C]) & 7) | ((BestQ1[C] & 31) << 3));
	}
	Out[3] = (BYTE)((BestFlip & 1) | ((BestDiff & 1) << 1) | ((BestCW2 & 7) << 2) | ((BestCW1 & 7) << 5));
	unsigned int Word = 0;
	for( INT Idx = 0; Idx < 16; Idx++ )
	{
		Word |= (unsigned int)((BestSel[Idx] >> 1) & 1) << (Idx ^ 8);
		Word |= (unsigned int)(BestSel[Idx] & 1) << ((16 + Idx) ^ 8);
	}
	appMemcpy(Out + 4, &Word, 4);
}

// 0 = legacy RGBA8, 1 = RGB565/RGBA4, 2 = ETC2 for opaque DXT1 (default).
// Override with the R36H_TEXTURE_MODE environment variable (see launcher).
static INT R36HTextureMode()
{
	static INT Mode = -1;
	if( Mode < 0 )
	{
		Mode = 2;
		const char* Env = getenv("R36H_TEXTURE_MODE");
		if( Env )
		{
			if( !strcmp(Env, "rgba8") ) Mode = 0;
			else if( !strcmp(Env, "lowbpp") ) Mode = 1;
			else if( !strcmp(Env, "etc2") ) Mode = 2;
		}
		debugf(TEXT("OpenGLDrv: R36H texture mode %i (0=RGBA8 1=RGB565/RGBA4 2=ETC2)"), Mode);
	}
	return Mode;
}

// DXT1 uses 1-bit alpha exactly when an encoder had to store a transparent
// pixel in a block, which is signalled by color0 <= color1 (unsigned RGB565).
// Those textures must not lose alpha to RGB565/ETC2-RGB, so they use RGBA4.
static UBOOL R36HDXT1HasAlpha(FTexture* Tex, INT Mip, INT Width, INT Height)
{
	if( !Tex || Width < 4 || Height < 4 )
		return 1; // conservative: keep alpha for tiny/unknown textures
	INT Pitch = ((Width + 3) / 4) * 8;
	INT Size = Pitch * ((Height + 3) / 4);
	TArray<BYTE> Blocks(Size);
	appMemzero(Blocks.GetTypedData(), Size);
	Tex->GetTextureData(Mip, Blocks.GetTypedData(), Pitch, TEXF_DXT1);
	for( INT Offset = 0; Offset + 4 <= Size; Offset += 8 )
	{
		unsigned short C0, C1;
		appMemcpy(&C0, &Blocks(Offset), 2);
		appMemcpy(&C1, &Blocks(Offset + 2), 2);
		if( C0 <= C1 )
			return 1;
	}
	return 0;
}

void FOpenGLTexture::Upload(GLenum Face,INT Level,FTexture* Source,INT SourceMip,ETextureFormat Format,INT MipWidth,INT MipHeight)
{
	if( !Source )
		return;

	if( IsDXTC(Format) )
	{
		INT Pitch = ((MipWidth + 3) / 4) * (Format == TEXF_DXT1 ? 8 : 16);
		INT Size = Pitch * ((MipHeight + 3) / 4);
		TArray<BYTE> Blocks(Size);
		appMemzero(Blocks.GetTypedData(),Size);
		Source->GetTextureData(SourceMip,Blocks.GetTypedData(),Pitch,Format);
		if( InternalFormat != GL_RGBA8 && InternalFormat != GL_RGB565 && InternalFormat != GL_RGBA4 && InternalFormat != GL_COMPRESSED_RGB8_ETC2 )
		{
			glCompressedTexSubImage2D(Face,Level,0,0,MipWidth,MipHeight,InternalFormat,Size,Blocks.GetTypedData());
			return;
		}
		// Static lightmaps have no UTexture to decompress them, so squish decodes every DXT texture. It writes RGBA, as GL wants it.
		TArray<BYTE> Data(MipWidth * MipHeight * 4);
		squish::DecompressImage(Data.GetTypedData(),MipWidth,MipHeight,Blocks.GetTypedData(),Format == TEXF_DXT1 ? squish::kDxt1 : Format == TEXF_DXT3 ? squish::kDxt3 : squish::kDxt5);
		if( InternalFormat == GL_RGBA8 )
		{
			glTexSubImage2D(Face,Level,0,0,MipWidth,MipHeight,GL_RGBA,GL_UNSIGNED_BYTE,Data.GetTypedData());
		}
		else if( InternalFormat == GL_COMPRESSED_RGB8_ETC2 )
		{
			// Transcode the decoded RGBA block by block (edge pixels replicated).
			INT BlocksX = (MipWidth + 3) / 4, BlocksY = (MipHeight + 3) / 4;
			TArray<BYTE> Packed(BlocksX * BlocksY * 8);
			BYTE BlockPixels[4 * 16];
			for( INT BY = 0; BY < BlocksY; BY++ )
				for( INT BX = 0; BX < BlocksX; BX++ )
				{
					for( INT Y = 0; Y < 4; Y++ )
						for( INT X = 0; X < 4; X++ )
						{
							INT SX = Min<INT>(BX * 4 + X, MipWidth - 1), SY = Min<INT>(BY * 4 + Y, MipHeight - 1);
							appMemcpy(BlockPixels + (Y * 4 + X) * 4, &Data((SY * MipWidth + SX) * 4), 4);
						}
					R36HEncodeETC2Block(BlockPixels, 16, Packed.GetTypedData() + (BY * BlocksX + BX) * 8);
				}
			glCompressedTexSubImage2D(Face,Level,0,0,MipWidth,MipHeight,InternalFormat,Packed.Num(),Packed.GetTypedData());
		}
		else if( InternalFormat == GL_RGB565 )
		{
			TArray<BYTE> Packed(MipWidth * MipHeight * 2);
			for( INT i = 0; i < MipWidth * MipHeight; i++ )
			{
				const BYTE* P = &Data(i * 4);
				unsigned short V = (unsigned short)(((P[0] >> 3) << 11) | ((P[1] >> 2) << 5) | (P[2] >> 3));
				appMemcpy(&Packed(i * 2), &V, 2);
			}
			glTexSubImage2D(Face,Level,0,0,MipWidth,MipHeight,GL_RGB,GL_UNSIGNED_SHORT_5_6_5,Packed.GetTypedData());
		}
		else // GL_RGBA4: DXT1 cutout and DXT3/DXT5 alpha textures.
		{
			TArray<BYTE> Packed(MipWidth * MipHeight * 2);
			for( INT i = 0; i < MipWidth * MipHeight; i++ )
			{
				const BYTE* P = &Data(i * 4);
				unsigned short V = (unsigned short)(((P[0] >> 4) << 12) | ((P[1] >> 4) << 8) | ((P[2] >> 4) << 4) | (P[3] >> 4));
				appMemcpy(&Packed(i * 2), &V, 2);
			}
			glTexSubImage2D(Face,Level,0,0,MipWidth,MipHeight,GL_RGBA,GL_UNSIGNED_SHORT_4_4_4_4,Packed.GetTypedData());
		}
		return;
	}

	TArray<BYTE> Data(MipWidth * MipHeight * 4);
	appMemzero(Data.GetTypedData(),Data.Num());
	if( Format == TEXF_L8 || Format == TEXF_RGB8 )
	{
		BYTE* Raw = (BYTE*)Source->GetRawTextureData(SourceMip);
		for( INT i=0; Raw && i<MipWidth*MipHeight; i++ )
		{
			BYTE* Pixel = &Data(i * 4);
			if( Format == TEXF_L8 )
				Pixel[0] = Pixel[1] = Pixel[2] = Raw[i];
			else
				appMemcpy(Pixel,&Raw[i * 3],3);
			Pixel[3] = 255;
		}
		Source->UnloadRawTextureData(SourceMip);
	}
	else
	{
		// The engine only converts these to RGBA8.
		if( Format != TEXF_RGBA8 && Format != TEXF_P8 && Format != TEXF_G16 )
			debugf(NAME_Warning,TEXT("OpenGLDrv: Texture format %i is not supported"),(INT)Format);
		Source->GetTextureData(SourceMip,Data.GetTypedData(),MipWidth * 4,TEXF_RGBA8);
	}

	SwapRedBlue(Data.GetTypedData(),MipWidth * MipHeight);
	glTexSubImage2D(Face,Level,0,0,MipWidth,MipHeight,GL_RGBA,GL_UNSIGNED_BYTE,Data.GetTypedData());
}
void FOpenGLTexture::Cache(FBaseTexture* Source)
{
	guard(FOpenGLTexture::Cache);

	INT SourceWidth		= Source->GetWidth(),
		SourceHeight	= Source->GetHeight();
	CachedRevision = Source->GetRevision();

	if( Source->GetRenderTargetInterface() )
	{
		if( Texture && Width == SourceWidth && Height == SourceHeight )
			return;
		Allocate(GL_TEXTURE_2D,GL_RGBA8,SourceWidth,SourceHeight,1);
		glGenRenderbuffers(1,&DepthStencil);
		glBindRenderbuffer(GL_RENDERBUFFER,DepthStencil);
		glRenderbufferStorage(GL_RENDERBUFFER,GL_DEPTH24_STENCIL8,Width,Height);
		glGenFramebuffers(1,&Framebuffer);
		glBindFramebuffer(GL_FRAMEBUFFER,Framebuffer);
		glFramebufferTexture2D(GL_FRAMEBUFFER,GL_COLOR_ATTACHMENT0,GL_TEXTURE_2D,Texture,0);
		glFramebufferRenderbuffer(GL_FRAMEBUFFER,GL_DEPTH_STENCIL_ATTACHMENT,GL_RENDERBUFFER,DepthStencil);
		if( glCheckFramebufferStatus(GL_FRAMEBUFFER) != GL_FRAMEBUFFER_COMPLETE )
			debugf(NAME_Warning,TEXT("OpenGLDrv: Incomplete render target %ix%i"),Width,Height);
		RenDev->GL.Framebuffer = Framebuffer;
		return;
	}

	if( FCompositeTexture* Composite = Source->GetCompositeTextureInterface() )
	{
		if( !Texture || Width != SourceWidth || Height != SourceHeight )
		{
			Allocate(GL_TEXTURE_2D,GL_RGBA8,SourceWidth,SourceHeight,1);
			ChildRevisions.Empty();
		}
		else
			BindForUpload(RenDev,Target,Texture);

		while( ChildRevisions.Num() < Composite->GetNumChildren() )
			ChildRevisions.AddItem(INDEX_NONE);
		for( INT i=0; i<Composite->GetNumChildren(); i++ )
		{
			INT			X, Y;
			FTexture*	Child = Composite->GetChild(i,&X,&Y);
			if( !Child || ChildRevisions(i) == Child->GetRevision() )
				continue;
			ChildRevisions(i) = Child->GetRevision();
			INT ChildWidth = Child->GetWidth(), ChildHeight = Child->GetHeight();
			TArray<BYTE> Data(ChildWidth * ChildHeight * 4);
			Child->GetTextureData(0,Data.GetTypedData(),ChildWidth * 4,TEXF_RGBA8);
			SwapRedBlue(Data.GetTypedData(),ChildWidth * ChildHeight);
			glTexSubImage2D(GL_TEXTURE_2D,0,X,Y,ChildWidth,ChildHeight,GL_RGBA,GL_UNSIGNED_BYTE,Data.GetTypedData());
		}
		return;
	}

	FCubemap*		Cubemap		= Source->GetCubemapInterface();
	FTexture*		Plain		= Source->GetTextureInterface();
	ETextureFormat	Format		= Source->GetFormat();
	INT				NumSourceMips = Source->GetNumMips(),
					FirstMip	= Source->GetFirstMip();

	while( FirstMip < NumSourceMips - 1 && Max(SourceWidth >> FirstMip,SourceHeight >> FirstMip) > RenDev->MaxTextureSize )
		FirstMip++;
	INT	TopWidth	= Max(1,SourceWidth >> FirstMip),
		TopHeight	= Max(1,SourceHeight >> FirstMip),
		Levels		= Max(1,NumSourceMips - FirstMip),
		MaxLevels	= 1;
	while( Max(TopWidth,TopHeight) >> MaxLevels )
		MaxLevels++;
	Levels = Min(Levels,MaxLevels);

	// ANGLE needs whole blocks on the top level, other sizes are decompressed.
	UBOOL Compressed = ((Format == TEXF_DXT1 && RenDev->SupportsDXT1) || ((Format == TEXF_DXT3 || Format == TEXF_DXT5) && RenDev->SupportsDXT35))
		&& TopWidth % 4 == 0 && TopHeight % 4 == 0;
	GLenum NewFormat;
	if( Compressed )
	{
		NewFormat = Format == TEXF_DXT1 ? GL_COMPRESSED_RGBA_S3TC_DXT1_EXT
			: Format == TEXF_DXT3 ? GL_COMPRESSED_RGBA_S3TC_DXT3_EXT
			: GL_COMPRESSED_RGBA_S3TC_DXT5_EXT;
	}
	else if( IsDXTC(Format) && R36HTextureMode() != 0 )
	{
		// R36H (Mali-G31, no DXT): RGBA8 costs 4 bytes/pixel of GPU RAM and
		// OOM-kills Onslaught maps. ETC2 is 0.5 bytes/pixel for opaque DXT1;
		// alpha textures keep alpha in RGBA4 (2 bytes/pixel).
		UBOOL HasAlpha = Format != TEXF_DXT1 || R36HDXT1HasAlpha(Cubemap ? Cubemap->GetFace(0) : Plain, FirstMip, TopWidth, TopHeight);
		if( HasAlpha )
			NewFormat = GL_RGBA4;
		else if( R36HTextureMode() == 2 && TopWidth >= 4 && TopHeight >= 4 )
			NewFormat = GL_COMPRESSED_RGB8_ETC2;
		else
			NewFormat = GL_RGB565;
		// Some drivers reject ETC2 sub-images that are not whole 4x4 blocks;
		// drop trailing 2x2/1x1 mips (the sampler minifies the last kept mip).
		if( NewFormat == GL_COMPRESSED_RGB8_ETC2 )
			while( Levels > 1 && ((TopWidth >> (Levels - 1)) < 4 || (TopHeight >> (Levels - 1)) < 4) )
				Levels--;
	}
	else
		NewFormat = GL_RGBA8;
	GLenum NewTarget = Cubemap ? GL_TEXTURE_CUBE_MAP : GL_TEXTURE_2D;

	if( !Texture || Target != NewTarget || InternalFormat != NewFormat || Width != TopWidth || Height != TopHeight || NumMips != Levels )
		Allocate(NewTarget,NewFormat,TopWidth,TopHeight,Levels);
	else
		BindForUpload(RenDev,Target,Texture);

	for( INT Level=0; Level<Levels; Level++ )
	{
		INT MipWidth = Max(1,TopWidth >> Level), MipHeight = Max(1,TopHeight >> Level);
		if( Cubemap )
			for( INT Face=0; Face<6; Face++ )
				Upload(GL_TEXTURE_CUBE_MAP_POSITIVE_X + Face,Level,Cubemap->GetFace(Face),FirstMip + Level,Format,MipWidth,MipHeight);
		else
			Upload(GL_TEXTURE_2D,Level,Plain,FirstMip + Level,Format,MipWidth,MipHeight);
	}

	unguard;
}

FOpenGLVertexStream::FOpenGLVertexStream(UOpenGLRenderDevice* InRenDev,QWORD InCacheId)
:	FOpenGLResource(InRenDev,InCacheId), Buffer(0), Size(-1)
{}

FOpenGLVertexStream::~FOpenGLVertexStream()
{
	// The bound VAO drops its references to a deleted buffer.
	RenDev->GL.NumStreams = INDEX_NONE;
	glDeleteBuffers(1,&Buffer);
}

#ifdef __EMSCRIPTEN__
// WebGL has no buffer mapping, the data goes through system memory and glBufferSubData.
static TArray<BYTE> UploadScratch;
#endif

// Maps the whole store with invalidation, so a buffer refilled every frame, like a skinned mesh, never waits for the GPU.
// NULL for an empty buffer.
static BYTE* MapWholeBuffer(GLenum Target,GLuint Buffer,INT& Size,INT NewSize,GLenum Usage)
{
	glBindBuffer(Target,Buffer);
	if( Size != NewSize )
	{
		glBufferData(Target,NewSize,NULL,Usage);
		Size = NewSize;
	}
#ifdef __EMSCRIPTEN__
	if( UploadScratch.Num() < Size )
		UploadScratch.Add(Size - UploadScratch.Num());
	return Size ? UploadScratch.GetTypedData() : NULL;
#else
	return Size ? (BYTE*)glMapBufferRange(Target,0,Size,GL_MAP_WRITE_BIT | GL_MAP_INVALIDATE_BUFFER_BIT) : NULL;
#endif
}

static void UnmapWholeBuffer(GLenum Target,INT Size)
{
#ifdef __EMSCRIPTEN__
	glBufferSubData(Target,0,Size,UploadScratch.GetTypedData());
#else
	glUnmapBuffer(Target);
#endif
}

void FOpenGLVertexStream::Cache(FVertexStream* Source)
{
	// ANGLE keeps a buffer's contents when its size changes, and reads them back from the GPU for that, which waits
	// for the frames in flight. A new buffer has nothing to keep, and the bound streams may name the old one.
	if( Buffer && Size != Source->GetSize() )
	{
		RenDev->GL.NumStreams = INDEX_NONE;
		glDeleteBuffers(1,&Buffer);
		Buffer = 0;
	}
	if( !Buffer )
		glGenBuffers(1,&Buffer);
	if( BYTE* Dest = MapWholeBuffer(GL_ARRAY_BUFFER,Buffer,Size,Source->GetSize(),Source->HintDynamic() ? GL_DYNAMIC_DRAW : GL_STATIC_DRAW) )
	{
		Source->GetStreamData(Dest);
		UnmapWholeBuffer(GL_ARRAY_BUFFER,Size);
	}
	CachedRevision = Source->GetRevision();
}

// A copy of the stream in which vertices at one position share the sum of their normals, kept beside
// the original under an id no engine resource has.
GLuint UOpenGLRenderDevice::SmoothStream(FVertexStream* Source)
{
	QWORD					Id = Source->GetCacheId() | ((QWORD)1 << 63);
	FOpenGLVertexStream*	Stream = (FOpenGLVertexStream*)GetCachedResource(Id);
	if( !Stream )
		Stream = new FOpenGLVertexStream(this,Id);
	if( Stream->Buffer && Stream->CachedRevision == Source->GetRevision() )
		return Stream->Buffer;

	FVertexComponent Components[MAX_VERTEX_COMPONENTS];
	INT NumComponents = Source->GetComponents(Components), Stride = Source->GetStride(), Position = INDEX_NONE, Normal = INDEX_NONE, Offset = 0;
	for( INT i=0; i<NumComponents; i++ )
	{
		if( Components[i].Function == FVF_Position )
			Position = Offset;
		if( Components[i].Function == FVF_Normal )
			Normal = Offset;
		Offset += Components[i].Type == CT_Color ? 4 : (4 - Components[i].Type) * sizeof(FLOAT);
	}

	TArray<BYTE> Data;
	Data.Add(Source->GetSize());
	if( Data.Num() )
		Source->GetStreamData(Data.GetTypedData());
	if( Position != INDEX_NONE && Normal != INDEX_NONE )
	{
		TMap<DWORD,FVector> Sums;
		for( INT Pass=0; Pass<2; Pass++ )
			for( INT i=0; i+Stride<=Data.Num(); i+=Stride )
			{
				FVector&	N = *(FVector*)&Data(i + Normal);
				DWORD		Hash = appMemCrc(&Data(i + Position),sizeof(FVector));
				FVector*	Sum = Sums.Find(Hash);
				if( Pass == 0 )
				{
					if( Sum )
						*Sum += N;
					else
						Sums.Set(Hash,N);
				}
				// Opposed normals cancel out and leave no direction.
				else if( Sum && Sum->SizeSquared() > 0.01f )
					N = Sum->SafeNormal();
			}
	}

	if( !Stream->Buffer )
		glGenBuffers(1,&Stream->Buffer);
	glBindBuffer(GL_ARRAY_BUFFER,Stream->Buffer);
	glBufferData(GL_ARRAY_BUFFER,Data.Num(),Data.Num() ? Data.GetTypedData() : NULL,GL_STATIC_DRAW);
	Stream->Size			= Data.Num();
	Stream->CachedRevision	= Source->GetRevision();
	return Stream->Buffer;
}

FOpenGLIndexBuffer::FOpenGLIndexBuffer(UOpenGLRenderDevice* InRenDev,QWORD InCacheId)
:	FOpenGLResource(InRenDev,InCacheId), Buffer(0), Size(-1)
{}

FOpenGLIndexBuffer::~FOpenGLIndexBuffer()
{
	if( RenDev->GL.ElementBuffer == Buffer )
		RenDev->GL.ElementBuffer = (GLuint)-1;
	glDeleteBuffers(1,&Buffer);
}

void FOpenGLIndexBuffer::Cache(FIndexBuffer* Source)
{
	if( !Buffer )
		glGenBuffers(1,&Buffer);
	// The element binding belongs to the VAO, which is always bound.
	if( BYTE* Dest = MapWholeBuffer(GL_ELEMENT_ARRAY_BUFFER,Buffer,Size,Source->GetSize(),GL_STATIC_DRAW) )
	{
		Source->GetContents(Dest);
		UnmapWholeBuffer(GL_ELEMENT_ARRAY_BUFFER,Size);
	}
	RenDev->GL.ElementBuffer = Buffer;
	CachedRevision = Source->GetRevision();
}

BYTE* FOpenGLDynamicBuffer::Lock(INT Bytes,INT Alignment,INT& Offset)
{
	Offset = ((Used + Alignment - 1) / Alignment) * Alignment;
	if( !Buffer )
		glGenBuffers(1,&Buffer);
	glBindBuffer(Target,Buffer);
	// Emitters may lock and then draw nothing.
	if( LockedBytes > 0 )
		Unlock(0);
	if( Offset + Bytes > Size )
	{
		// Orphaning gives a fresh store, the GPU may still read the old one.
		Size = Max(Size,Max(Bytes,1 << 20));
		glBufferData(Target,Size,NULL,GL_DYNAMIC_DRAW);
		Offset = 0;
	}
	Used = Offset + Bytes;
#ifndef __EMSCRIPTEN__
	if( MapRanges )
	{
		// Unsynchronized, nothing has drawn from this range since the store was orphaned.
		// Native drivers, phone ones above all, may copy or wait on glBufferSubData into a buffer the GPU still reads.
		// No invalidate, Adreno answers it with a fresh allocation and a free on every map.
		BYTE* Result = Bytes > 0 ? (BYTE*)glMapBufferRange(Target,Offset,Bytes,GL_MAP_WRITE_BIT | GL_MAP_UNSYNCHRONIZED_BIT) : NULL;
		LockedBytes = Result ? Bytes : 0;
		return Result;
	}
#endif
	// Uploading with glBufferSubData keeps ANGLE's system memory copy current. WebGL has no mapping at all.
	LockedOffset	= Offset;
	LockedBytes		= Bytes;
	if( Scratch.Num() < Bytes )
		Scratch.Add(Bytes - Scratch.Num());
	return Bytes > 0 ? Scratch.GetTypedData() : NULL;
}

void FOpenGLDynamicBuffer::Unlock(INT Bytes)
{
	// Lock left the buffer bound.
	if( LockedBytes > 0 )
	{
#ifndef __EMSCRIPTEN__
		if( MapRanges )
			glUnmapBuffer(Target);
		else
#endif
		if( Bytes > 0 )
			glBufferSubData(Target,LockedOffset,Min(Bytes,LockedBytes),Scratch.GetTypedData());
	}
	LockedBytes = 0;
}

void FOpenGLDynamicBuffer::Release()
{
	if( Buffer )
		glDeleteBuffers(1,&Buffer);
	Buffer = 0;
	Size = Used = LockedBytes = 0;
	Scratch.Empty();
}

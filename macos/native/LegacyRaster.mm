#import "LegacyRaster.h"

#include <algorithm>
#include <array>
#include <cctype>
#include <charconv>
#include <cstdint>
#include <iterator>
#include <string>
#include <string_view>
#include <unordered_map>
#include <vector>

namespace {
using Text = std::string_view;
using Pixel = std::array<uint8_t,4>;

class Reader {
public:
    explicit Reader(Text source) : rest(source) {}
    Text rest;
    int byte() {
        if (rest.empty()) return -1;
        const int value = (uint8_t)rest.front();
        rest.remove_prefix(1);
        return value;
    }
    Text token(bool comments = false) {
        while (!rest.empty()) {
            if (std::isspace((uint8_t)rest.front())) { rest.remove_prefix(1); continue; }
            if (comments && rest.front()=='#') {
                const auto end = rest.find_first_of("\r\n");
                rest.remove_prefix(end==Text::npos ? rest.size() : end);
                continue;
            }
            break;
        }
        const size_t end = rest.find_first_of(comments ? " \t\r\n\v\f#" : " \t\r\n\v\f");
        const Text word = rest.substr(0,end);
        rest.remove_prefix(word.size());
        return word;
    }
    int number(bool comments = false) {
        const Text word = token(comments);
        int value;
        const auto result = std::from_chars(word.data(),word.data()+word.size(),value);
        return result.ec==std::errc{} && result.ptr==word.data()+word.size() ? value : -1;
    }
    int variableInteger() {
        int value = 0;
        for (int i=0; i<4; ++i) {
            const int part = byte();
            if (part<0) break;
            value = (value<<7) | (part&127);
            if (!(part&128)) return value;
        }
        return -1;
    }
};

struct Raster {
    size_t width = 0, height = 0;
    __strong NSMutableData *data;
    bool allocate(int w,int h,size_t budget) {
        if (w<=0 || h<=0 || size_t(w)>budget/size_t(h)) return false;
        width = w; height = h;
        data = [NSMutableData dataWithLength:width*height*sizeof(Pixel)];
        return data != nil;
    }
    Pixel *pixels() { return static_cast<Pixel *>(data.mutableBytes); }
    CGImageRef image() const {
        CGDataProviderRef provider = CGDataProviderCreateWithCFData((__bridge CFDataRef)data);
        if (!provider) return nullptr;
        CGColorSpaceRef color = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        CGImageRef result = CGImageCreate(width,height,8,32,width*4,color,kCGImageAlphaLast,
            provider,nullptr,true,kCGRenderingIntentDefault);
        CGColorSpaceRelease(color);
        CGDataProviderRelease(provider);
        return result;
    }
};

Pixel gray(uint8_t level) { return {level,level,level,255}; }

bool packedMonochrome(Reader &input, Raster &output, bool leastSignificantFirst, bool setIsWhite) {
    const size_t stride = (output.width+7)/8;
    if (input.rest.size()/stride < output.height) return false;
    Pixel *pixels = output.pixels();
    for (size_t y=0; y<output.height; ++y) {
        for (size_t x=0; x<output.width; ++x) {
            const int bit = leastSignificantFirst ? x%8 : 7-x%8;
            const bool set = (uint8_t(input.rest[y*stride+x/8])>>bit)&1;
            *pixels++ = gray(set==setIsWhite ? 255 : 0);
        }
    }
    return true;
}

bool readWBMP(Reader &input,Raster &output,size_t budget) {
    if (input.byte()!=0 || input.byte()!=0) return false;
    const int width = input.variableInteger(), height = input.variableInteger();
    if (width<=0 || size_t(height)>input.rest.size()/((size_t(width)+7)/8)) return false;
    return output.allocate(width,height,budget) && packedMonochrome(input,output,false,true);
}

bool readPNM(Reader &input,Raster &output,size_t budget) {
    const Text magic = input.token(true);
    if (magic.size()!=2 || magic[0]!='P' || magic[1]<'1' || magic[1]>'6') return false;
    const int kind = magic[1]-'0';
    const int width = input.number(true), height = input.number(true);
    const bool ascii = kind<=3;
    const bool monochrome = kind==1 || kind==4;
    const bool rgb = kind==3 || kind==6;
    const int maximum = monochrome ? 1 : input.number(true);
    if (maximum<=0 || maximum>65535 || width<=0 || height<=0) return false;
    if (!ascii) {
        const int separator = input.byte();
        if (separator<0 || !std::isspace(separator)) return false;
        if (separator=='\r' && !input.rest.empty() && input.rest.front()=='\n') input.byte();
    }
    const size_t stride = kind==4 ? (size_t(width)+7)/8 : size_t(width)*(rgb ? 3 : 1)*(maximum>255 && !ascii ? 2 : 1);
    if (size_t(height)>input.rest.size()/stride || !output.allocate(width,height,budget)) return false;
    if (kind==4) return packedMonochrome(input,output,false,false);
    auto sample = [&] {
        if (ascii) return input.number(true);
        const int first = input.byte();
        if (maximum<=255 || first<0) return first;
        const int second = input.byte();
        return second<0 ? -1 : (first<<8)|second;
    };
    auto scale = [maximum](int value) { return uint8_t((value*255+maximum/2)/maximum); };
    Pixel *pixels = output.pixels();
    for (size_t i=0; i<output.width*output.height; ++i) {
        const int r = sample(), g = rgb ? sample() : r, b = rgb ? sample() : r;
        if (r<0 || r>maximum || g<0 || g>maximum || b<0 || b>maximum) return false;
        pixels[i] = monochrome ? gray(r ? 0 : 255) : Pixel{scale(r),scale(g),scale(b),255};
    }
    return true;
}

bool readXBM(Reader &input,Raster &output,size_t budget) {
    int width = 0, height = 0;
    const auto brace = input.rest.find('{');
    if (brace==Text::npos) return false;
    Reader header(input.rest.substr(0,brace));
    for (Text token=header.token(); !token.empty(); token=header.token()) {
        if (token!="#define") continue;
        const Text name = header.token();
        if (name.size()>=6 && name.substr(name.size()-6)=="_width") width = header.number();
        if (name.size()>=7 && name.substr(name.size()-7)=="_height") height = header.number();
    }
    if (width<=0 || height<=0) return false;
    Text data = input.rest.substr(brace+1);
    const size_t bytes = (size_t(width)+7)/8*size_t(height);
    if (bytes>data.size()/3 || !output.allocate(width,height,budget)) return false;
    std::string packed;
    packed.reserve(bytes);
    while (packed.size()<bytes) {
        const auto offset = data.find("0x");
        if (offset==Text::npos) return false;
        data.remove_prefix(offset+2);
        unsigned value;
        const auto parsed=std::from_chars(data.data(),data.data()+data.size(),value,16);
        if (parsed.ec!=std::errc{} || value>255) return false;
        packed.push_back(char(value));
        data.remove_prefix(parsed.ptr-data.data());
    }
    Reader raster(packed);
    return packedMonochrome(raster,output,true,false);
}

bool quotedLine(Reader &input,std::string &line) {
    while (!input.rest.empty() && input.rest.front()!='"') {
        if (input.rest.substr(0,2)=="/*") {
            const auto close = input.rest.find("*/",2);
            if (close==Text::npos) return false;
            input.rest.remove_prefix(close+2);
        } else input.byte();
    }
    if (input.byte()<0) return false;
    line.clear();
    for (int ch=input.byte(); ch>=0; ch=input.byte()) {
        if (ch=='"') return true;
        if (ch=='\\') {
            ch = input.byte();
            if (ch!='"' && ch!='\\') return false;
        }
        if (ch=='\n' || ch=='\r') return false;
        line.push_back(char(ch));
    }
    return false;
}

#include "NamedColors.h"

Pixel xpmColor(std::string name) {
    for (char &c:name) c=std::tolower((uint8_t)c);
    if (name=="none") return {0,0,0,0};
    if (name.size()>1 && name.front()=='#' && (name.size()-1)%3==0 && name.size()<=13) {
        const size_t digits = (name.size()-1)/3;
        Pixel result = {0,0,0,255};
        const unsigned maximum = (1U<<(4*digits))-1;
        for (size_t i=0; i<3; ++i) {
            unsigned component;
            const char *start = name.data()+1+i*digits;
            const auto parsed = std::from_chars(start,start+digits,component,16);
            if (parsed.ec!=std::errc{} || parsed.ptr!=start+digits) return gray(0);
            result[i] = (component*255+maximum/2)/maximum;
        }
        return result;
    }
    const auto found = std::lower_bound(std::begin(cssColors),std::end(cssColors),Text(name),
        [](const auto &entry,Text value) { return entry.first<value; });
    if (found!=std::end(cssColors) && found->first==name) {
        const auto rgb=found->second;
        return {uint8_t(rgb>>16),uint8_t(rgb>>8),uint8_t(rgb),255};
    }
    return gray(0);
}

bool readXPM(Reader &input,Raster &output,size_t budget) {
    if (input.rest.find("XPM")!=3) return false;
    std::string line;
    if (!quotedLine(input,line)) return false;
    Reader header(line);
    const int width = header.number(), height = header.number(), count = header.number(), keySize = header.number();
    if (width<=0 || height<=0 || count<=0 || count>65536 || keySize<=0 || keySize>64 ||
        size_t(height)>input.rest.size()/(size_t(width)*keySize) || size_t(count)>input.rest.size()/size_t(keySize) ||
        !output.allocate(width,height,budget)) return false;
    std::unordered_map<Text,Pixel> colors;
    std::vector<std::string> symbols;
    symbols.reserve(count);
    for (int i=0; i<count; ++i) {
        if (!quotedLine(input,line) || line.size()<=size_t(keySize)) return false;
        symbols.push_back(line.substr(0,keySize));
        Reader fields(Text(line).substr(keySize));
        std::string color;
        int best = 0, field = 0;
        for (Text word=fields.token(); !word.empty(); word=fields.token()) {
            if (word=="c") field=4;
            else if (word=="g") field=3;
            else if (word=="g4") field=2;
            else if (word=="m") field=1;
            else if (word=="s") field=0;
            else if (field>best) {
                color.assign(word);
                best=field;
            }
        }
        if (!colors.emplace(symbols.back(),xpmColor(color)).second) return false;
    }
    Pixel *pixels = output.pixels();
    for (size_t y=0; y<output.height; ++y) {
        if (!quotedLine(input,line) || line.size()!=output.width*size_t(keySize)) return false;
        for (size_t x=0; x<output.width; ++x) {
            const auto found=colors.find(Text(line).substr(x*keySize,keySize));
            if (found==colors.end()) return false;
            *pixels++=found->second;
        }
    }
    return true;
}
}

CGImageRef PSCreateLegacyRaster(NSURL *url,size_t budget) {
    using Decoder = bool (*)(Reader &, Raster &,size_t);
    Decoder decode = nullptr;
    NSString *suffix = url.pathExtension.lowercaseString;
    if ([suffix isEqualToString:@"wbmp"]) decode=readWBMP;
    else if ([suffix isEqualToString:@"xbm"]) decode=readXBM;
    else if ([suffix isEqualToString:@"xpm"]) decode=readXPM;
    else if ([@[@"pbm",@"pgm",@"ppm",@"pnm"] containsObject:suffix]) decode=readPNM;
    if (!decode) return nullptr;
    NSData *data = [NSData dataWithContentsOfURL:url options:NSDataReadingMappedIfSafe error:nil];
    if (!data.length) return nullptr;
    Reader input(Text(static_cast<const char *>(data.bytes),data.length));
    Raster result;
    return decode(input,result,budget) ? result.image() : nullptr;
}
